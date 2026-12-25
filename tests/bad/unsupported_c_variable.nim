# expect: unsupported 5
# A variable of the C library has no value at compile time.
import std/syncio
var optind {.importc, header: "<unistd.h>".}: cint
echo optind
