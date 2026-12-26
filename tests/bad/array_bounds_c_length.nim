# expect: out-of-bounds 8 array_bounds_c_length.c
# lengi: --array-bounds
import std/syncio
{.compile: "c/array_bounds_c_length.c".}
proc run(): cint {.importc: "run".}
echo run()
