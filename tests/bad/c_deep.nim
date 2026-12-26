# expect: unsupported 6 c_deep.c
import std/syncio
{.compile: "c/c_deep.c".}
proc run(): cint {.importc: "run".}
echo run()
