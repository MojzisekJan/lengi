# Values change their owner without a copy.
import std/syncio

type Holder = object
  items: seq[string]

proc take(h: sink Holder): int = h.items.len

proc main =
  var a = @["a text that is stored on the heap"]
  var b = @["another text that is stored on the heap", "b"]
  swap(a, b)
  echo a.len, " ", b[0]
  let c = move(a)
  echo a.len, " ", c[1]
  var h = Holder(items: c)
  echo take(h)
  h = Holder(items: b)
  echo h.items[0]
  h.items = h.items
  echo h.items.len

main()
