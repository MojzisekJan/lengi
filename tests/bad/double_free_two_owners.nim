# expect: double-free 13
import std/syncio

type Buffer = object
  data: unchecked ptr UncheckedArray[int]
  len: int

proc initBuffer(n: int): Buffer =
  result = Buffer(data: cast[ptr UncheckedArray[int]](alloc0(n * sizeof(int))), len: n)

proc close(b: Buffer) =
  if b.data != nil:
    dealloc(b.data)

proc main =
  let a = initBuffer(3)
  let b = a
  echo a.len + b.len
  close(a)
  close(b)

main()
