# expect: leak 3 own_c_leak.c
import std/syncio
{.compile: "c/own_c_leak.c".}
proc run(): cint {.importc: "run".}
echo run()
