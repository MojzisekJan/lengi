# expect: unsupported 5
# A variable of the C library has no value at compile time.
import std/syncio
var timezone {.importc, header: "<time.h>".}: int
echo timezone
