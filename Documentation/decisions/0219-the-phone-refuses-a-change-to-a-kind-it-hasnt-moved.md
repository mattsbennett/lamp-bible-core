# 0219. The phone refuses a change to a kind it hasn't moved

The phone moves its old library into core's as it opens, one kind at a time
(0217). A kind can still be waiting once the app is open, because its claim
couldn't be made. The app used to read and save such a kind in the old store,
so every feature had two paths, and the old one was rarely run.

A waiting kind now refuses an import or a removal by hand before anything is
placed. Lamp says to close it and open it again, which tries the move once
more. Highlights go further: they are read and saved only in the library, so
until they have moved, none are shown and a new mark is refused.

## Considered options

- **Keep the old store's path as a fallback.** Each rule would need holding
  twice, for a state that usually ends at the next opening.
- **Save into core's library early.** The next try at the move may erase what
  the library has of a kind it hasn't claimed, and the change with it.

## Consequences

A person's own save can be refused, which Lamp avoids elsewhere. The rows
already in the old store aren't touched, and wait for the next opening.

Notes and writing refuse imports and removals of their modules too, but until
they have moved, their other saves still go to the old store.
