# expect: out-of-bounds 6 own_c_bounds.c
import std/syncio
{.compile: "c/own_c_bounds.c".}
proc run(): cint {.importc: "run".}
echo run()
