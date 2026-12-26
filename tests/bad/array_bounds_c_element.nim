# expect: out-of-bounds 8 array_bounds_c_element.c
# lengi: --array-bounds
import std/syncio
{.compile: "c/array_bounds_c_element.c".}
proc run(): cint {.importc: "run".}
echo run()
