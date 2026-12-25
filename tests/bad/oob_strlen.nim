# expect: out-of-bounds 11
import std/syncio

proc strlen(s: cstring): csize_t {.importc, header: "<string.h>".}

proc main =
  # four letters and no terminating zero
  let p = cast[ptr UncheckedArray[char]](alloc(4))
  for i in 0..3:
    p[i] = 'a'
  echo int(strlen(cast[cstring](p)))
  dealloc(p)

main()
