# expect: invalid-pointer 17
import std/syncio

type
  Block = object
    words: array[4, int]
  Copy = object
    dest, source: ptr Block

proc main =
  let good = cast[ptr Block](alloc0(sizeof(Block)))
  let c = cast[ptr Copy](alloc(sizeof(Copy)))
  c.dest = good
  c.source = good
  c.source = cast[ptr Block](12345678)
  echo "set"
  c.dest[] = c.source[]

main()
