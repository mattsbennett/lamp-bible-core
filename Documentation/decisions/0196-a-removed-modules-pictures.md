# 0196. A removed module leaves its pictures on the server

This closes the gap in 0074 and 0075 where removing a module left its
media behind. When the reader removes a book, commentary or dictionary,
Lamp deletes its local picture folder only when no other installed module
names it, since the volume can give two spellings of an ID the same folder.

A removal from another device can arrive while a new picture is still
waiting to upload. For any such removal Lamp deletes only files whose
bytes match the last upload or install at the same path on the active
server, and removes the folder only if it is empty.

The archive can contain just the pictures’ names, so deleting the server
copies could leave a reader who installs it again with no way to recover
them. We accept the storage cost and fetch those members only for an
installed module or a live archive that this pass successfully installs.
