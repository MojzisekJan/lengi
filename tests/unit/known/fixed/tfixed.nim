# lengi: known out-of-bounds
proc f() =
  let p = cast[ptr int](alloc0(8))
  p[] = 1
  dealloc p
f()
