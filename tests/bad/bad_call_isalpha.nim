# expect: bad-call 6
import std/syncio
proc isalpha(c: cint): cint {.importc, header: "<ctype.h>".}
proc main =
  let c = cast[int8](200'u8)
  echo isalpha(cint(c)) != 0
main()
