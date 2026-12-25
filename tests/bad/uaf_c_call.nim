# expect: use-after-free 10
import std/syncio

proc memcmp(a, b: unchecked pointer; n: csize_t): cint {.importc, header: "<string.h>".}

proc main =
  let a = alloc0(32)
  let b = alloc0(32)
  dealloc(b)
  echo memcmp(a, b, csize_t(32))
  dealloc(a)

main()
