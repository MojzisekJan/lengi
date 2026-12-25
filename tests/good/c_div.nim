# C functions that return a struct.
import std/syncio

type
  DivT {.importc: "div_t", header: "<stdlib.h>".} = object
    quot, rem: cint
  LongDivT {.importc: "ldiv_t", header: "<stdlib.h>".} = object
    quot, rem: clong
  LongLongDivT {.importc: "lldiv_t", header: "<stdlib.h>".} = object
    quot, rem: clonglong

proc cdiv(a, b: cint): DivT {.importc: "div", header: "<stdlib.h>".}
proc ldiv(a, b: clong): LongDivT {.importc: "ldiv", header: "<stdlib.h>".}
proc lldiv(a, b: clonglong): LongLongDivT {.importc: "lldiv", header: "<stdlib.h>".}

proc show(a, b: cint) =
  let r = cdiv(a, b)
  echo r.quot, " ", r.rem

show 17, 5
show -17, 5
show 17, -5
show low(cint), 1
let r = ldiv(-9_000_000_000, 7)
echo r.quot, " ", r.rem
echo lldiv(high(int64), -10).rem
var results = [cdiv(1, 1), cdiv(1, 1)]
results[1] = cdiv(100, 7)
echo results[0].quot, " ", results[1].quot, " ", results[1].rem
