# 0203. The KJV is a checked download

Lamp does not offer the KJV in the UK, so it can't ship inside the app, which
is the same file everywhere. Outside the UK the app offers it as a download
the reader asks for. Its address, size and SHA-256 are compiled into core, and
nothing else is ever handed to an install. The server refuses by country; a
phone also checks its App Store storefront before offering.

It keeps the ID `KJV`, and what a reader made in it is left as it was while
none is held: a stored default and highlights stay under that ID, and a tab
on it waits, saved but out of the tab bar.

## Considered options

- Fetching it by itself after the update. The request shows the server an IP
  address and uses mobile data, so the reader asks for it.
- A list of downloads read from the server. It could offer more without an
  app update, but the hash would come from the same place as the file.
- Leaving the tab in the bar. It would open on a translation that isn't there.

## Consequences

A new build of the module needs a new folder on the server and an app update.
The old file stays up for the apps that pin it.
