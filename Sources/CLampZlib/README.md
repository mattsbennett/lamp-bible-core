# CLampZlib

zlib 1.3.1, unmodified, from <https://zlib.net/fossils/zlib-1.3.1.tar.gz>
(SHA-256 `9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23`,
the same as the GitHub release asset). Only the files deflate and inflate
need are kept, with `gzguts.h`, which `zutil.c` includes for zlib's own
allocator; `LICENSE` is zlib's.

Built with `Z_PREFIX`, so its symbols are `z_`-prefixed and never collide
with the zlib a process already links. `Z_PREFIX` leaves `z_errmsg` alone,
as it already starts with `z_`, and a stock zlib exports that name too, so
`Package.swift` renames it `z_lamp_errmsg`. Every other exported symbol is
one a stock zlib does not have. `LampDeflate` is its only user.

Carried rather than taken from the system because a published file's bytes
depend on the encoder: Android's zlib is Chromium's fork and some Linux
distributions ship zlib-ng, either of which may encode differently at the
same level, and Windows has none.
