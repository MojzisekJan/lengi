# expect: out-of-bounds 5 own_c_heap.c
import std/syncio
{.compile: "c/own_c_heap.c".}
proc run(): cint {.importc: "run".}
echo run()
