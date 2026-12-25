# expect: uninit-use 18
import std/syncio

type
  Header = object
    kind, size, flags: int32
  Message = object
    id: int
    header: Header

proc readHeader(kind, size: int32): Header {.noinit.} =
  result.kind = kind
  result.size = size

proc newMessage(id: int; kind, size: int32): Message =
  Message(id: id, header: readHeader(kind, size))

proc isUrgent(m: Message): bool = (m.header.flags and 4'i32) != 0'i32

proc main =
  let m = newMessage(1, 2'i32, 64'i32)
  let queued = m
  if isUrgent(queued): echo "urgent"
  else: echo "later"

main()
