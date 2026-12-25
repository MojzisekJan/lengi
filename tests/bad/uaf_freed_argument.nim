# expect: use-after-free 10
import std/syncio

type Text = object
  data: ptr UncheckedArray[char]
  len: int

proc show(t: Text) {.noinline.} =
  for i in 0..<t.len:
    stdout.write t.data[i]
  echo ""

proc main =
  var t = Text(data: cast[ptr UncheckedArray[char]](alloc(3)), len: 3)
  for i in 0..2:
    t.data[i] = 'a'
  show(t)
  dealloc(t.data)
  show(t)

main()
