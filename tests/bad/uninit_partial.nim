# expect: uninit-use 10
import std/syncio

proc main =
  # two of the four bytes are set
  let p = cast[ptr UncheckedArray[uint8]](alloc(4))
  p[0] = 1'u8
  p[1] = 0'u8
  let whole = cast[ptr uint32](p)[]
  if whole > 0x10000'u32:
    echo "large"
  dealloc(p)

main()
