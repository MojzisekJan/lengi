# expect: invalid-pointer 10
import std/syncio

type
  Copy = object
    dest, source: nil pointer
    size: int

proc run(c: ptr Copy) =
  copyMem cast[pointer](c.dest), cast[pointer](c.source), c.size

proc main =
  let c = cast[ptr Copy](alloc0(sizeof(Copy)))
  c.source = alloc0(32)
  c.dest = cast[pointer](12345678)
  c.size = 32
  run c
  echo "copied"

main()
