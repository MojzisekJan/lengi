# expect: use-after-free 6 own_c_stack.c
import std/syncio
{.compile: "c/own_c_stack.c".}
proc run(): cint {.importc: "run".}
echo run()
