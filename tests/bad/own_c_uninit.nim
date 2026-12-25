# expect: uninit-use 4 own_c_uninit.c
import std/syncio
{.compile: "c/own_c_uninit.c".}
proc run(): cint {.importc: "run".}
echo run()
