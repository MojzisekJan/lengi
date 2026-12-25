# expect: write-to-const 3 own_c_literal.c
import std/syncio
{.compile: "c/own_c_literal.c".}
proc run(): cint {.importc: "run".}
echo run()
