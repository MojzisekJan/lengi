# expect: bad-shift 5
import std/syncio

proc mask(bits: int): uint64 {.noinline.} =
  result = (1'u64 shl bits) - 1'u64

proc main =
  echo mask(8)
  echo mask(64)

main()
