# Slide lists drawn from kept pictures (issue #6)

Planned by Fable on 2026-12-07, against core a9f41fb0, iOS 651753e and Mac 798c7dd3. The plan's claims were checked against the code before it was adopted.

## Why

On the phone, a deck's slide list draws every thumbnail as a live `LampPresentationSlideCanvas`. A large deck with a picture behind nearly every slide stutters when its list is scrolled on an iPhone 16. Device recordings, about 40 s of scrolling each:

| | Before | After a9f41fb0 |
|---|---|---|
| Hitches | 267, 6.2 s late | 285, 5.6 s late |
| Worst hitch | 270 ms | 50 ms |
| Readability judgement | 18% of main thread | 5.7% |
| File stats on main | 11% | 0 |

What remains is the cost of live canvases: Core Animation commit, AttributeGraph updates, text layout, and 146–213 offscreen passes from blurred covers. The Mac's Slide Studio strip already draws each slide once and keeps it (`SlideThumbnailPictures`). By its own measurement on a 91-slide deck, that cut scrolling from about 50 ms of main thread a frame to about 17M instructions.

## Shape

- **One type in core.** `LampSlidePictures` lives in `LampPresentationUI`, shared by both apps. It needs core internals: `revisionKey(of:)`, `picturesToRead`, `LampSlidePictureReads`. The Mac's type isn't moved verbatim, because it stats every file and resolves paths fresh on the main thread at each look.
- **Drawn by the same canvas.** Pictures are made with `ImageRenderer` (`compact: true`, `drawnAssetURL`), with the environment set explicitly: display scale, direction, legibility weight and Dynamic Type size. `lampSlidePicturesOffMain` is off inside the renderer, which runs no `.task`.
- **Keyed and freshened.** The key is slide id, pixel size and direction. The entry holds the full request and a label: each file the slide draws from, with the stamp its revision had in the main thread's table as the slide was drawn. A picture is labelled, drawn and kept in one stretch of the main actor, and only where nothing changed in it; it stands while every stamp does (see "Revision: label, draw and keep in one step").
- **Memory.** NSCache with a 64 MB limit on iOS (about one 100-slide deck) and 160 MB on the Mac.
- **Pace.** First draws are spread out: one per run-loop turn, visible rows first, cancelled waiters dropped. A row keeps its size, and shows its ground until its picture arrives.
- **Video slides** are stills, as the list already draws them; the movie's revision is in the key.
- **Thumbnails show the whole slide**, as today: no call site sets a reveal step.
- **Accessibility.** The picture view carries the canvas's accessibility label.
- **Not on disk yet.** That waits on measurement (item 9).

## Items

1. **Core: `LampSlidePictures`, draw and keep.** It's in-memory only. Tests:
   - the picture is the canvas's own drawing;
   - it agrees with the hosted live canvas;
   - any request field change redraws;
   - a replaced file drops only its slide's picture;
   - `kept` reads no revision on the main thread;
   - a file replaced mid-draw keeps nothing;
   - scale doubles the read size.

   Record 0161 goes with it.
2. **Core: async pipeline and the `LampSlidePicture` view.** The files' revisions and the pictures at the drawn size are read off the main thread first, then one draw per turn, visible rows before ahead. A video slide's movie is still checked on the main thread as it is drawn (whether it is there, and its size): a known cost, written down in record 0161. The view takes its shelf from an environment key, and each draw is signposted.
3. **Phone: `DeckViewerView`'s slide list adopts.** Decided by recording R1.
4. **Phone: the slide behind the list sheet stops playing video while the list is up.** That is the 4% video-tint cost.
5. **Core: one revision sweep per shelf**, once a second, off the main thread, for files with a mounted picture. A still list then sees a replaced file within about a second.
6. **Core and phone: draw the rest of the deck when idle**, held while scrolling. Decided by recording R2.
7. **Phone: `DeckLibraryView`'s cover adopts.**
8. **Mac adopts.** `SlideThumbnailPictures` is deleted and its tests move to core. Precondition: the readiness check before a draw must cover the AppKit picture's size. On the Mac, the reduced backdrop and its readability can be cached while the full-size `NSImage` was let go, and the render's `focusedFillContent` then reads the whole file on the main thread for its size (`size(at:)`). Keep the dimensions apart from the image, or make the check include them, so the off-main retry handles that eviction (Codex, round 6).
9. **Disk tier,** only if R2 misses after item 6. It would use `Library/Caches/LampSlidePictures/` (unsynced), PNG files, a SHA-256 key over every drawing input, a 128 MB cap and least-recently-used eviction.
10. **Cleanup.** The off-main flag's list path goes, and the reduced-picture cache's phone limit is lowered if measured.

The presenter remote's next-slide preview stays live: it's one unscrolled canvas, and a kept picture there would flash on every click.

## Measurement

Same deck, iPhone 16, Release build, Hitches and Time Profiler plus the draw signposts.

| Recording | What | Fixed when |
|---|---|---|
| R1 (warm) | Open the list, wait for every draw, then scroll for 40 s | Hitch time at most 5 ms/s (today about 140 ms/s); no hitch over 33 ms; no canvas bodies on the main thread except the stage |
| R2 (cold) | Fresh launch, open the list, scroll at once | Draw p50 at most 12 ms and p95 at most 25 ms; first screen within 250 ms; hitch time at most 20 ms/s |
| Memory | VM Tracker with the list fully drawn | No higher than today's list |

Neither the Lean model in `Verification/` nor `coverage.json` is touched.

## Revision: label, draw and keep in one step (after Codex rounds 1–5)

Four review rounds kept finding new orderings of one race: a slide's draw against its files changing. The hole was "read the revisions before and after a draw, and keep if they agree". Two equal samples taken across awaits don't prove nothing changed in between; a file can be replaced and put back.

**Mechanism.** There is no per-slide generation and no superseding of draws.

1. **Change stamps.** `LampPresentationAssetRevisions` gets one `UInt64` counter under its lock, never reset.
   - Each kept revision carries a `stamp`, taken from the counter whenever that path's revision changes, or is first held (including after a clear). Re-reading the same value keeps the stamp.
   - `stamp(of:)` replaces `known(of:)`.
2. **`drawNow`: one synchronous stretch on the main actor.** `Turns.draw` calls it in the same stretch as its cancellation check:
   - resolve each `slide.assetPaths` file on main and read its stamp; a missing stamp means the slide isn't ready and waits for an off-main read and another turn;
   - render with the resolver wrapped, noting any answer that differs;
   - read the stamps again;
   - keep only if nothing differed. The entry's label is `[(url, stamp)]`.

   On main, `revision(of:)` returns the held revision without touching the disk, so "what the canvas read" is "what the table held during the render". The canvas itself is unchanged.
3. **`kept()`** is valid only while every file's stamp equals the label, and drops a stale entry when it finds one. Draws never drop entries, so the round-3 rule goes.
4. **`picture()`:**
   1. read the files off main (this only brings the table up to date);
   2. return `kept()` if there is one;
   3. otherwise draw in turn;
   4. read the files again;
   5. return `kept()`, or loop.

   The before and after reads no longer label anything.
5. **Clears are announced.** When either bounded table clears (the revision table `kept`, or `LampPresentationAssetChanges.changes`), the generation of every affected change object is bumped on main, asynchronously. Mounted rows re-evaluate; stamps from before the clear never match again.

**Tests (each must bite):**
- a revision that changes and changes back gets a new stamp, and a clear never reuses one;
- round 4 end to end: replace a file and then restore it during a draw, and the kept picture shows the restored file;
- a table change during the draw keeps nothing, even when it changes back;
- a picture is kept in the same turn it is drawn;
- a resolver answering differently during a draw keeps nothing;
- clearing the revision table tells every watcher;
- change watchers dropped past the bound are told.

**Still recorded, not fixed:**
- **The movie check.** It goes to the disk directly, bypassing the table. Record 0161's "a cost, not a wrong picture" is amended: a movie that goes away and comes back during a draw can leave a picture inked as if there were no movie. The fix already named (pass the pre-read's movie facts into the canvas) closes both.
- **The image cache's stat-then-read** can hold newer pixels under an older revision. Live canvases share this.
- **Two rows of one slide id with different styles** displace each other on the shelf. This costs a redraw, never a wrong picture.

**Left after Codex round 7, loop closed (rare, low impact):**
- **Path resolution on the main thread after a path-table clear (P2).** `kept()` finds each file through `drawnAssetURL`, which resolves symlinks on the main thread when its 4,096-path table has just been cleared. Trigger: more than 4,096 distinct paths looked at in a session. Cost: one resolution per file of each row shown, once, as the live canvas's own resolver already pays. Fix: a lookup that reads only the table and tells an unknown path from one that leads nowhere, leaving misses to the off-main read.
- **An entry evicted as it is inserted (P3).** Where `NSCache.setObject` evicts the entry it is given, the shelf's watcher counts it after its eviction, and the slides' encodings aren't let go when the shelf empties; they stay bounded by bytes. Fix: count the entry before inserting it.
- **Files the compact canvas doesn't draw (P3).** The label covers every `assetPaths` file, so replacing a file a layout ignores redraws the slide once. Fix: take the files from the canvas's drawing plan.
- **The read-priority test's start (P3).** It waits for three readers synchronously; were the line cut to two readers, it would hang rather than fail. Fix: await the start signals.
