# Copies, moves and comparisons of zero bytes, also with nil, one past the end and freshly made empty containers.
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(8))
  p[0] = 5
  copyMem(addr p[1], addr p[0], 0)
  copyMem(p, addr p[1], 0)
  moveMem(addr p[1], p, 0)
  zeroMem(addr p[1], 0)
  echo cmpMem(p, addr p[1], 0)
  echo p[0]
  dealloc(p)
  var empty: seq[int] = @[]
  let copy = empty
  for x in copy: empty.add x
  echo empty.len, " ", copy.len
  let none = newSeq[string](0)
  echo none.len
  var s = ""
  s.add ""
  echo s.len, " ", s == ""

main()
