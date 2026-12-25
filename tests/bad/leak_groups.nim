# expect: leak 9
# a and b share a block. c refers to a cycle: d and e refer to each other, d and f too. Behind d is g. The sizes
# tell the blocks apart in the reports.
import std/syncio

proc connect(source, target: pointer; slot = 0) =
  cast[ptr UncheckedArray[pointer]](source)[slot] = target

proc newBlock(size: int): pointer = cast[pointer](alloc0(size))

proc main =
  let
    a = newBlock(16)
    shared = newBlock(24)
    b = newBlock(32)
    c = newBlock(40)
    d = newBlock(48)
    e = newBlock(56)
    f = newBlock(64)
    g = newBlock(72)
  connect a, shared
  connect b, shared
  connect c, d
  connect d, e
  connect d, f, 1
  connect d, g, 2
  connect e, d
  connect f, d
  echo "connected"

main()
