# Waits much longer than the search may take.
import std / os

proc read(fd: int32; p: pointer; n: int): int {.importc, header: "<unistd.h>".}

proc main =
  var c = 'x'
  discard read(0'i32, addr c, 1)
  discard execShellCmd("sleep 30")

main()
