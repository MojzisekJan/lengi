## Two headers with the same names.
import std/syncio
import header_second

{.feature: "assumeSync".}

var
  Limit {.importc: "LIMIT", header: "first.h".}: cint
  Only {.importc: "ONLY_FIRST", header: "first.h".}: cint

type Size {.importc: "struct Size", header: "first.h".} = object
  a: cint

let other = second()
echo Limit, " ", Only, " ", sizeof(Size), " ", other[0], " ", other[1], " ", other[2]
