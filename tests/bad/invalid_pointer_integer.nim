# expect: invalid-pointer 8
import std/syncio

proc register(base: int): ptr int32 = cast[ptr int32](base + 0x40)

proc main =
  let p = register(0x1000)
  p[] = 1'i32
  echo "written"

main()
