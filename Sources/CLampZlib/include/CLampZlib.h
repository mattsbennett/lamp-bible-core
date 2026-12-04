// zlib 1.3.1, carried by core so every platform deflates the same bytes.
// Z_PREFIX renames its symbols (z_deflate, z_inflate, …) so this copy never
// collides with a zlib the process already links, as Foundation does on
// Apple platforms. The C sources are compiled with the same define.
#ifndef Z_PREFIX
#define Z_PREFIX 1
#endif
#include "zlib.h"
