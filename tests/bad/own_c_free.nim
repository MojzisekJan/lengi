# expect: use-after-free 8 own_c_free.c
import std/syncio
{.compile: "c/own_c_free.c".}
proc run(): cint {.importc: "run".}
echo run()
