# 0161. A slide list shows pictures its canvas drew and kept

A deck's slide list drew every thumbnail as a live slide canvas. On an
iPhone 16, a deck with a photo behind nearly every slide hitched for 5.6 s of
40 s of scrolling, even once judgements were kept and the disk was no longer
asked on the main thread. What remained was the cost of live canvases: Core
Animation commits, AttributeGraph updates, text layout and the offscreen
passes of blurred covers. So a list shows each slide as a picture,
`LampSlidePictures`, shared by both apps. The picture is drawn once by the
same canvas, small, through `ImageRenderer`. It is drawn in the list's size,
scale, reading direction, legibility weight and Dynamic Type size, and with
the same path resolution a drawn slide uses. It is kept in memory, by slide,
pixels and direction, with the whole request but the slide's speaker notes,
which are never drawn: a notes-only edit keeps the picture. A picture is
labelled, drawn and kept in one stretch of the main actor. Each file the slide draws from is
found, and the stamp of its revision taken from the table of revisions the
main thread holds; the slide is drawn through a resolver that notes any file
found elsewhere; the stamps are taken again. It is kept, labelled with them,
only where nothing differed. On the main thread the canvas takes every
revision from that same table, so the label is what the drawing read. A
revision that changes, even back to what it was, is stamped anew, so a kept
picture stands only while nothing it was drawn from changed. Asked whether
it is kept, a picture is checked against the stamps held, and the disk is
not asked; one found stale is let go. Revisions are read off the main thread
only to bring that table up to date. A clear of the table, or of the
watchers a row holds, is told to the rows showing pictures, so none keeps
one no stamp can vouch for. A video slide is a still, as the list
already drew it. The presenter remote's next-slide preview stays live: it is
one canvas and isn't scrolled, and a kept picture there would flash at every
click.

## Considered options

- **Keep live canvases and make them cheaper**: a9f41fb0 took judgements and
  file checks off the main thread, and the list still hitched for as long.
  What was left is the cost of being a live view.
- **A thumbnail renderer of its own**: it would drift from the slide as
  shown. Drawn by the canvas, a picture is the slide as the list drew it.
- **The Mac strip's `SlideThumbnailPictures` as it was**: it checks every
  file and resolves paths afresh on the main thread at each look, which is
  what a9f41fb0 took out of the canvas.
- **Pictures on disk now**: a cache on disk needs a key over every drawing
  input, a cap and eviction, and the cold-start measurement may show it isn't
  needed. It waits on that measurement (`../SlideListPicturesPlan.md`,
  item 9).

## Consequences

- A file replaced while a slide's picture is kept is seen once its revision
  is read again: when the row next appears, and once a second while it is
  shown once the shelf's sweep lands (plan item 5).
- Memory is bounded by the shelf's limit: 64 MB on iOS, about one deck of a
  hundred slides, and 160 MB on the Mac.
- A known cost: a slide whose picture behind it is a video still has its
  movie looked at on the main thread as it is drawn. The canvas asks whether
  the movie is there and its size (`movingTones`), and, with no readable
  poster, whether it is there (`backdropSource`). That is one or two file
  system calls per video slide, once per session, when its picture is first
  drawn; three slides in the deck this was measured on. Those calls go to
  the disk, not the table of revisions, so the label doesn't cover them: a
  movie that goes away and comes back while its slide is drawn can leave a
  picture drawn as if it had no movie, kept until the slide's files next
  change. It stays because moving it changes the canvas's shape. The fix,
  which closes both, is to pass the movie facts the off-main pre-read finds
  into the canvas, so its draw looks at no file.
- The picture cache reads a file's revision and then the file, so a file
  replaced between the two can be held as newer pixels under the older
  revision. Live canvases share this; it is not the list's own.
- Two rows of one slide at one size and direction but different styles take
  each other's place on the shelf: a redraw, never a wrong picture.
