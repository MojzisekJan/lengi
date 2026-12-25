# expect: write-to-const 8
import std/syncio

proc memset(dest: unchecked pointer; value: cint; n: csize_t): pointer {.importc, header: "<string.h>".}

proc main =
  let s = cstring"some text"
  discard memset(cast[pointer](s), cint(32), csize_t(4))
  echo s

main()
