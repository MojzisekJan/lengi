# expect: use-after-free 14
## The second `add` frees the block. Both use one instance of the generic, which has the position of the first call.
import std/syncio

type Shape = object
  name: string
  size: int

proc main() =
  var list: seq[Shape] = @[]
  list.add Shape(name: "circle", size: 1)
  let first = addr list[0]
  list.add Shape(name: "line", size: 2)
  echo first.size

main()
