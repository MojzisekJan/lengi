type Buf = object
  data: ptr UncheckedArray[int]
proc fill(b: Buf; n: int) =
  for i in 0 .. n:
    b.data[i] = i
proc main =
  let b = Buf(data: cast[ptr UncheckedArray[int]](alloc(4 * sizeof(int))))
  fill(b, 4)
  dealloc b.data
main()
