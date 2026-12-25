# expect: out-of-bounds 11
import std/syncio

proc open(path: cstring; flags: cint): cint {.importc: "open", header: "<fcntl.h>".}
proc read(fd: cint; buf: nil pointer; n: csize_t): clong {.importc: "read", header: "<unistd.h>".}

proc main() =
  let p = alloc(16)
  let fd = open(cstring"/etc/passwd", cint(0))
  if fd >= 0:
    discard read(fd, p, csize_t(1) shl 50)
  dealloc p

main()
