# lengi: known out-of-bounds
proc f() =
  let p = cast[ptr int](alloc0(8))
  dealloc p
  p[] = 1
f()
