## Structs and constants of a header in the folder of the program. The declarations are incomplete, and one field has the
## wrong size.
import std/syncio

{.feature: "assumeSync".}

type
  Record {.importc: "Record", header: "header_own.h".} = object
    number: int64
    last: uint16
  Pair {.importc: "struct Pair", header: "header_own.h".} = object
    low: int32               ## a short in C
    high: int

var
  First {.importc: "FIRST", header: "header_own.h".}: cint
  Limit {.importc: "LIMIT", header: "header_own.h".}: uint32
  LimitAsInt {.importc: "LIMIT", header: "header_own.h".}: int32
  NameSize {.importc: "NAME_SIZE", header: "header_own.h".}: uint

proc main() =
  var r = Record(number: 5'i64, last: 6'u16)
  let copy = r
  r.last = 9'u16
  echo sizeof(r), " ", copy.number, " ", copy.last, " ", r.last, " ", int(cast[uint](addr r.last) - cast[uint](addr r))
  var p = Pair(low: -2'i32, high: 40)
  p.low = p.low - 1'i32
  echo sizeof(p), " ", p.low, " ", p.high
  echo First, " ", Limit, " ", LimitAsInt, " ", NameSize

main()
