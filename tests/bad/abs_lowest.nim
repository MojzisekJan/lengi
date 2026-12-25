# expect: bad-call 7
import std/syncio

proc abs(x: cint): cint {.importc: "abs", header: "<stdlib.h>".}

proc main(x: cint) =
  echo abs(x)

main(low(cint))
