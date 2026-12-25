# expect: bad-conversion 3 own_c_convert.c
import std/syncio
{.compile: "c/own_c_convert.c".}
proc run(): cint {.importc: "run".}
echo run()
