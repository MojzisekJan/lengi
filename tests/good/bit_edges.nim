# Bit functions of std at the edges, zero included, and bits of partly written words.
import std/[syncio, bitops]

proc main =
  for x in [0'u64, 1'u64, 0x8000000000000000'u64, high(uint64), 0x80'u64, 0x8000'u64, 0x80000000'u64, 0x0123456789abcdef'u64]:
    echo countSetBits(x), " ", countSetBits(uint32(x and 0xffffffff'u64)), " ", countSetBits(uint16(x and 0xffff'u64)), " ",
      countSetBits(uint8(x and 0xff'u64))
    echo leadingZeroBits(x), " ", trailingZeroBits(x), " ", firstSetBit(x), " ", leadingZeroBits(uint8(x and 0xff'u64)), " ",
      trailingZeroBits(uint16(x and 0xffff'u64)), " ", leadingZeroBits(uint32(x and 0xffffffff'u64))
    echo byteSwap(x), " ", byteSwap(uint16(x and 0xffff'u64))
  # only the byte in the middle is written, the masks and shifts leave nothing else
  let p = cast[ptr UncheckedArray[uint8]](alloc(8))
  p[2] = 0xa5'u8
  let word = cast[ptr uint64](p)
  echo (word[] and 0xff0000'u64) shr 16, " ", (word[] shr 16) and 0xff'u64, " ", (word[] shl 40) shr 56
  let half = cast[ptr uint32](p)
  echo (half[] shl 8) shr 24, " ", ((half[] xor 0x5a0000'u32) shr 16) and 0xff'u32
  echo ((word[] or 0xffffffffff00ffff'u64) shr 16) and 0xff'u64
  # the upper byte of a signed number decides about its sign
  p[5] = 0x80'u8
  echo cast[ptr int16](addr p[4])[] shr 8, " ", int(cast[ptr int16](addr p[4])[]) shr 40
  dealloc(p)

main()
