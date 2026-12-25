# write of zero bytes.
import std/syncio
proc cWrite(fd: cint; p: pointer; n: csize_t): int {.importc: "write", header: "<unistd.h>".}
proc main =
  var c = 'x'
  echo cWrite(1.cint, addr c, csize_t(0))
main()
