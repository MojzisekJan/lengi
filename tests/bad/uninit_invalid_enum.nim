# expect: uninit-use 17
import std/syncio

type Color = enum
  Red, Green, Blue

proc weight(c: Color): int {.noinline.} =
  case c
  of Red: result = 10
  of Green: result = 20
  of Blue: result = 30

proc main =
  # 7 is no value of the enum, so no branch sets the result
  var number = 7'u8
  let c = cast[Color](number)
  if weight(c) > 15:
    echo "heavy"

main()
