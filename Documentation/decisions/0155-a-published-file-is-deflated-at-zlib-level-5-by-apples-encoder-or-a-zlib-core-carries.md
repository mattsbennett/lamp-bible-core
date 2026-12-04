# 0155. A published file is deflated at zlib level 5, by Apple's encoder or by a zlib core carries

A published file's digest is its packed bytes, so every platform must pack the
same content to the same bytes. Apple's `COMPRESSION_ZLIB` is zlib at level 5
(not zlib's default, 6), raw DEFLATE, memLevel 8. Off Apple, `LampZlib` uses
`LampDeflate` over zlib 1.3.1 carried in core (`CLampZlib`, symbols prefixed),
at those settings, given its input whole as Apple's encoder is, since zlib's
bytes can depend on where its input runs out. The Mac's tests hold the two to
the same bytes. A system zlib was rejected because Android's is Chromium's
fork, some Linux distributions ship zlib-ng, and Windows has none, any of which
could pack differently at the same level. Changing the level or the encoder
republishes every collection once.
