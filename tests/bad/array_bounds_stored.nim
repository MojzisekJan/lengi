# expect: out-of-bounds 18
# lengi: --array-bounds
import std/syncio
type
  Buffer = object
    data: array[8, char]
    used: int
  Cursor = object
    at: ptr UncheckedArray[char]
    name: string

proc cursor(b: ptr Buffer): Cursor =
  Cursor(at: cast[ptr UncheckedArray[char]](addr b.data[0]), name: "c")

proc main =
  var b = Buffer(data: ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'], used: 3)
  let list = @[cursor(addr b), cursor(addr b)]
  list[1].at[8] = 'x'
  echo b.used
main()
