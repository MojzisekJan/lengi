# Functions of the C library with exact buffer sizes.
import std/syncio

proc strlen(s: cstring): csize_t {.importc, header: "<string.h>".}
proc memcmp(a, b: unchecked pointer; n: csize_t): cint {.importc, header: "<string.h>".}
proc memset(dest: unchecked pointer; value: cint; n: csize_t): pointer {.importc, header: "<string.h>".}
proc memcpy(dest, src: unchecked pointer; n: csize_t): pointer {.importc, header: "<string.h>".}

proc main =
  let p = cast[ptr UncheckedArray[char]](alloc(6))
  discard memset(p, cint(ord('x')), csize_t(5))
  p[5] = '\0'
  echo int(strlen(cast[cstring](p)))
  let q = alloc(6)
  discard memcpy(q, p, csize_t(6))
  echo memcmp(p, q, csize_t(6)) == 0
  p[2] = 'a'
  echo memcmp(p, q, csize_t(6)) < 0
  # the difference comes before the end of the shorter block
  echo cast[cstring](p)
  dealloc(p)
  dealloc(q)

main()
