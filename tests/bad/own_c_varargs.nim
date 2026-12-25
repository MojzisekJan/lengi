# expect: out-of-bounds 7 own_c_varargs.c
import std/syncio
{.compile: "c/own_c_varargs.c".}
proc run(): cint {.importc: "run".}
echo run()
