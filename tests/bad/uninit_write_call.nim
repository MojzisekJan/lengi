# expect: uninit-use 11
import std/syncio

proc cWrite(fd: cint; buf: unchecked pointer; n: csize_t): int {.importc: "write", header: "<unistd.h>".}

proc main =
  let p = cast[ptr UncheckedArray[char]](alloc(8))
  for i in 0..5:
    p[i] = 'x'
  p[7] = '\n'
  discard cWrite(cint(1), p, csize_t(8))
  dealloc(p)

main()
