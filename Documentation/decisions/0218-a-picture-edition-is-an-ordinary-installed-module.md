# 0218. A picture edition is an ordinary installed module

The UBS handbooks' pictures are too large to ship in the app, and the bundled
text doesn't name them. So each edition with pictures is a whole dictionary, a
checked download the reader asks for. It installs under the bundled
dictionary's own ID, as a file opened by hand would, and is read in its place.
Whether to offer one is read from the modules here and never stored, so a copy
that came by sync or by hand ends the offer too, and Lamp never installs over
it.

## Considered options

- Bundling text that names the pictures, and downloading only the pictures.
  The text would stay current and nothing would sync, but it needs a new bundle
  and a second kind of download in both apps.
- Keeping the editions off the sync server. Sync would then need an exception
  for a module the reader installed.
- Recording that the edition was downloaded. A copy that arrived another way
  would leave the record wrong.

## Consequences

- An edition syncs as any installed module does. All three put about 278 MB on
  the server and on the reader's other devices.
- "Never installs over it" is about this device. Where another device has sent
  the server a dictionary of the reader's own with this ID, and this one hasn't
  received it yet, a download here is the later choice and replaces it, as a
  file opened by hand would.
- An app update with newer bundled text doesn't change the text of a reader who
  has the edition. The first app to change those texts has to offer a newer
  edition to them.
- Removing the module brings the bundled text back. On the Mac the picture files
  stay, since the bundled dictionary still has that ID. The phone opens its
  library without the bundle, so there they go with the module.
