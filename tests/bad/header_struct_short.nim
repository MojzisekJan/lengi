# expect: out-of-bounds 9
# The declaration has only the first field, but C copies the 128 bytes of the struct.
import std/syncio

type Storage {.importc: "struct sockaddr_storage", header: "<sys/socket.h>".} = object
  ss_family: uint16

proc first(p: ptr Storage): Storage {.noinline.} =
  result = p[]

proc main() =
  let block1 = cast[ptr Storage](alloc0(16))
  block1.ss_family = 2'u16
  let s = first(block1)
  echo s.ss_family
  dealloc block1

main()
