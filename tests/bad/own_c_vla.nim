# expect: out-of-bounds 4 own_c_vla.c
import std/syncio
{.compile: "c/own_c_vla.c".}
proc run(): cint {.importc: "run".}
echo run()
