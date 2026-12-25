# expect: out-of-bounds 8
import std/syncio

proc write(fd: cint; buf: nil pointer; n: csize_t): clong {.importc: "write", header: "<unistd.h>".}

proc main() =
  let p = alloc0(16)
  discard write(cint(1), p, csize_t(1) shl 50)
  dealloc p

main()
