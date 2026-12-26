# expect: out-of-bounds 5
# allocator: default
proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(16))
  p[2] = 5
  dealloc p
main()
