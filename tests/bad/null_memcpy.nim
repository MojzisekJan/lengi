# expect: null-access 11
import std/syncio

proc memcpy(dest, src: unchecked pointer; n: csize_t): pointer {.importc, header: "<string.h>".}

proc source(n: int): unchecked pointer =
  if n > 100: alloc(n) else: nil

proc main =
  var buf = [1, 2, 3, 4]
  discard memcpy(addr buf[0], source(8), csize_t(16))
  echo buf[0]

main()
