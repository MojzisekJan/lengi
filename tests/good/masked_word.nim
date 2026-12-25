# Reads a word of which only the low half was written, and masks the rest away. The string code does the same.
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[uint8]](alloc(4))
  p[0] = 1'u8
  p[1] = 2'u8
  let whole = cast[ptr uint32](p)[]
  echo whole and 0xFFFF'u32
  dealloc(p)

main()
