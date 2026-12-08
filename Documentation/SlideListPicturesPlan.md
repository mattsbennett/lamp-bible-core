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
- **Keyed and freshened.** The key is slide id, pixel size and direction. The entry holds the full request and the revision of every file the slide draws from. Revisions are read before and after a draw, and a picture is kept only if they agree.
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

   Record 0160 goes with it.
2. **Core: async pipeline and the `LampSlidePicture` view.** The files' revisions and the pictures at the drawn size are read off the main thread first, then one draw per turn, visible rows before ahead. A video slide's movie is still checked on the main thread as it is drawn (whether it is there, and its size): a known cost, written down in record 0160. The view takes its shelf from an environment key, and each draw is signposted.
3. **Phone: `DeckViewerView`'s slide list adopts.** Decided by recording R1.
4. **Phone: the slide behind the list sheet stops playing video while the list is up.** That is the 4% video-tint cost.
5. **Core: one revision sweep per shelf**, once a second, off the main thread, for files with a mounted picture. A still list then sees a replaced file within about a second.
6. **Core and phone: draw the rest of the deck when idle**, held while scrolling. Decided by recording R2.
7. **Phone: `DeckLibraryView`'s cover adopts.**
8. **Mac adopts.** `SlideThumbnailPictures` is deleted and its tests move to core.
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
