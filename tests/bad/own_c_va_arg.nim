# expect: bad-call 2 own_c_va_arg.c
import std/syncio
{.compile: "c/own_c_va_arg.c".}
proc run(): clong {.importc: "run".}
echo run()
