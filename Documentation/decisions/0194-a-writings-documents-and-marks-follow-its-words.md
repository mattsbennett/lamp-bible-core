# 0194. A writing's documents and marks follow its words

Rescuing a writing under a fresh ID used to leave its documents and review
marks where the writer could no longer reach them. They follow the words
into My Writing. Sources, chats and the workspace's revision history for
the draft and its documents stay under the old ID, along with the last
synced draft. Sync cannot retire every member of a renamed workspace and
would fetch the old tree again.

An open editor still needs the original files and may save its draft
beside the rescue. The move waits for that save to choose the destination,
or for the editor to close. Setting every deletion aside instead would keep
hidden copies on every device, even when nobody had a draft.

The rescue link can outlive the move, and a draft can recover without a
link. The journal entry commits with the words so a quit cannot lose the
move. Only the device holding that entry queues the old paths before
moving files. A conflicting document gets a kept copy. Its marks merge
under the name of that copy. Deleting the destination cancels the move.

The journal starts with existing rescue links. Earlier draft recoveries
left no link, so their documents and marks stay under the old ID.
