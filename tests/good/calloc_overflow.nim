# The product of both arguments does not fit into 64 bits, so calloc has to fail.
import std/syncio
proc calloc(n, size: csize_t): nil pointer {.importc, header: "<stdlib.h>".}
proc allocate(n, size: csize_t): nil pointer {.noinline.} = calloc(n, size)
proc main =
  var n = csize_t(1) shl 61
  let p = allocate(n + csize_t(1), csize_t(8))
  echo p == nil
main()
