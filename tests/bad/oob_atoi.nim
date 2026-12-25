# expect: out-of-bounds 7
import std/syncio
proc atoi(s: cstring): cint {.importc, header: "<stdlib.h>".}
proc main =
  let digits = cast[ptr array[3, char]](alloc(3))
  digits[] = ['1', '2', '3']
  echo atoi(cast[cstring](digits))
  dealloc digits
main()
