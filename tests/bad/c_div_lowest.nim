# expect: bad-call 11
import std/syncio

type
  DivT {.importc: "div_t", header: "<stdlib.h>".} = object
    quot, rem: cint

proc cdiv(a, b: cint): DivT {.importc: "div", header: "<stdlib.h>".}

proc main(a, b: cint) =
  echo cdiv(a, b).quot

main(low(cint), -1)
