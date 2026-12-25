# expect: out-of-bounds 7
# The variable of the C file has 4 bytes.
import std/syncio
{.compile: "c/own_c_variable.c".}
var counter {.importc: "own_c_counter".}: int64

echo counter
