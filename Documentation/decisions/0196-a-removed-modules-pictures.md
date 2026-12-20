# 0196. A removed module leaves its pictures on the server

Removing a book, commentary or dictionary frees its local picture folder
only when no other installed module names it, since the volume can give
two spellings of an ID the same folder. The archive can contain just the
pictures’ names, so deleting the server copies could leave a reader who
installs it again with no way to recover them. We accept the storage cost
and fetch those members only for an installed module or a live archive
that this pass successfully installs.
