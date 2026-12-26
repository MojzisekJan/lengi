# expect: out-of-bounds 5 c_vla_rows.c
import std/syncio
{.compile: "c/c_vla_rows.c".}
proc run(): cint {.importc: "run".}
echo run()
