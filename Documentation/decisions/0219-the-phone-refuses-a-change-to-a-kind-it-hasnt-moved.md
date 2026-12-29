# 0219. The phone refuses a change to a kind it hasn't moved

The phone moves its old library into core's as it opens, one kind at a time
(0217). A kind can still be waiting once the app is open, because its claim
couldn't be made. The app used to read and save such a kind in the old store,
so every feature had two paths, and the old one was rarely run.

A waiting kind now refuses an import or a removal by hand before anything is
placed. Lamp says to close it and open it again, which tries the move once
more. Highlights, notes and writing go further: they are read, searched and
saved only in the library. Until one of them has moved, none of it is shown, no
editor opens on it and a save is refused.

## Considered options

- **Keep the old store's path as a fallback.** Each rule would need holding
  twice, for a state that usually ends at the next opening.
- **Save into core's library early.** The next try at the move may erase what
  the library has of a kind it hasn't claimed, and the change with it.

## Consequences

A person's own save can be refused, which Lamp avoids elsewhere.

By then the old store has nothing of the kind. Lamp doesn't open while it has,
unless the person chooses to open without it, and then its rows go to Set Aside
first. So the open app never looks in the old store for a module, and a row
there holds no ID.

If an editor already holds words when its save is refused, Lamp keeps them on
the page and says to copy them before closing it.
