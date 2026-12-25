# expect: bad-call 2 own_c_callback.c
import std/syncio
{.compile: "c/own_c_callback.c".}
proc visit(a: clong): cint {.cdecl.} = cint(a)
proc run(f: proc (a: clong): cint {.cdecl.}): cint {.importc: "run".}
echo run(visit)
