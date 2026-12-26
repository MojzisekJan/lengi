# expect: out-of-bounds 4 array_bounds_c_param.c
# lengi: --array-bounds
import std/syncio
{.compile: "c/array_bounds_c_param.c".}
proc run(): cint {.importc: "run".}
echo run()
