# expect: bad-shift 5
import std/syncio

proc high(x: uint32; n: int): uint32 {.noinline.} =
  result = x shr n

proc main =
  echo high(0xFF00'u32, 8)
  echo high(0xFF00'u32, 32)

main()
