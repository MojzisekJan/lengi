# expect: out-of-bounds 12
# lengi: --array-bounds
type T = object
  a: array[4, int32]
  b: int32

proc main =
  let t = cast[ptr T](alloc(sizeof(T)))
  t.a = [1'i32, 2, 3, 4]
  t.b = 99
  let p = cast[ptr UncheckedArray[int32]](addr t.a[0])
  p[4] = 7
  dealloc t
main()
