# expect: unsupported 5
# The macro is a string, and only the linker knows its address.
import std/syncio
var Format {.importc: "PRId64", header: "<inttypes.h>".}: cstring
echo $Format
