# 0168. A slash separates workspace path parts, and stored names keep their identity

A mark can join a slash into one Swift character, hiding a directory from a
link check or a source from sync. Split at every U+002F scalar and accept
otherwise valid names beginning with marks, including at creation. A ban on
new names would still leave Lamp responsible for recovering, transferring
and deleting existing files and folders derived from writing IDs.

## Consequences

A filesystem can distinguish spellings Swift considers equal. Check
containment and remove a directory prefix using the same bytes of the
standardized paths, including the separating slash.

Logical keys keep Swift string equality and the layouts keep their existing
normalization, including NFC for published document and skill reference
names. Workspace folders still include the hash of the original writing ID.
Changing those identities would require migrating ledger keys and server
paths together, or older clients could lose track of offloaded files and
their deletions. On Linux two canonically equivalent filenames can coexist
on disk, but one Swift dictionary keyed by string cannot represent both.
