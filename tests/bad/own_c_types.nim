# expect: bad-call 6
# The C function has a parameter of the type long.
import std/syncio
{.compile: "c/own_c_types.c".}
proc run(x: cint): clong {.importc: "run".}
echo run(3)
