# expect: double-free 5 own_c_twice.c
import std/syncio
{.compile: "c/own_c_twice.c".}
proc run(): cint {.importc: "run".}
echo run()
