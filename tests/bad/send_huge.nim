# expect: out-of-bounds 10
import std/syncio

proc socketpair(family, kind, protocol: cint; ends: ptr cint): cint {.importc: "socketpair", header: "<sys/socket.h>".}
proc send(fd: cint; buf: nil pointer; n: csize_t; flags: cint): clong {.importc: "send", header: "<sys/socket.h>".}

proc main() =
  var ends = [cint(0), cint(0)]
  let p = alloc0(16)
  if socketpair(cint(1), cint(1), cint(0), addr ends[0]) == 0: discard send(ends[0], p, high(csize_t), cint(0))
  dealloc p

main()
