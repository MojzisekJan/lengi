# expect: div-by-zero 3 own_c_zero.c
import std/syncio
{.compile: "c/own_c_zero.c".}
proc run(): cint {.importc: "run".}
echo run()
