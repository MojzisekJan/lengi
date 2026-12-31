# expect: bad-call 6 own_c_vprintf.c
import std/syncio
{.compile: "c/own_c_vprintf.c".}
proc log(format: cstring) {.importc: "log_line", varargs.}
log("%d of %d\n", cint(1), cint(2))
log("%d of %f\n", cint(1), cint(2))
