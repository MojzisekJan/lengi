# lengi: known use-after-free, the fix waits for the new buffer type
proc f() =
  let p = cast[ptr int](alloc0(8))
  dealloc p
  p[] = 1
f()
