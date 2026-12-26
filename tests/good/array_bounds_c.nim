# lengi: --array-bounds
import std/syncio
{.compile: "c/array_bounds_c.c".}
proc run(): cint {.importc: "run".}
echo run()
