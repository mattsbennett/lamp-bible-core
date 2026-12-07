# 0159. Off Apple, a file's attributes are unknown and no filesystem's identity is trusted

Two answers core's file layer gives on Apple rest on measurements made there:
that APFS keeps a change time the kernel owns and never reuses an inode, so a
digest may be kept against a file's identity (0007), and which extended
attributes a Mac writes for itself, so a source carrying only those may be
deleted once its bytes are on the server (`LampVerifiedFileRead`). Nobody has
measured another platform's. So off Apple, `LampPlatformFile` names no
filesystem, and every file is reread on every pass, as 0001 required
everywhere; and it lists no attributes and asks for no resource fork, and
unknown counts as present, so nothing is deleted on the strength of its
digest. Before this, the stubs answered "none", which would have let a
caller delete a file whose attributes no store keeps. Records 0007 and 0012
stand on Apple. The cost is a full read of the library each pass, which on a
large one is seconds of I/O, and an app off Apple cannot offload a source.

## Considered options

- **Trust ext4, btrfs and XFS by `statfs`'s magic number**: they keep a
  nanosecond change time, but a library also sits under overlay, FUSE and
  network mounts that report their own type, and none was measured. A
  filesystem can join the list once it is, as APFS did.
- **List Linux's extended attributes against the same list**: the list is
  Apple's names, so every attribute a Linux system writes would keep its
  file, and Android puts `security.selinux` on every one. The answer would
  be "keep" either way, with more code.
