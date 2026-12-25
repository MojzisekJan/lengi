# expect: use-after-free 7
# The compiler passes the object by its address, so the block that is gone is read inside of the proc.
import std/syncio
type Big = object
  a, b, c, d: int

proc sum(x: Big): int = x.a + x.b + x.c + x.d

proc main =
  let p = cast[ptr Big](alloc0(sizeof(Big)))
  p.a = 5
  echo sum(p[])
  dealloc p
  echo sum(p[])
main()
