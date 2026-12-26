# expect: out-of-bounds 7 array_bounds_c_name.c
# lengi: --array-bounds
import std/syncio
{.compile: "c/array_bounds_c_name.c".}
proc run(): cint {.importc: "run".}
echo run()
