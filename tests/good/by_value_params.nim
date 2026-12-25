# Aggregates by value: read only, changed by the proc, passed twice, and as the source and the target of one call.
import std/syncio
type Big = object
  a, b, c, d: int

proc sum(x: Big): int = x.a + x.b + x.c + x.d
proc swapped(x: Big): Big = Big(a: x.d, b: x.c, c: x.b, d: x.a)
proc both(x, y: Big): int = x.a * 10 + y.a

proc changed(x: Big; to: var Big): int =
  # `x` and `to` may be the same variable of the caller
  to.a = 100
  result = x.a

proc main =
  var v = Big(a: 1, b: 2, c: 3, d: 4)
  echo sum(v)
  v = swapped(v)
  echo v.a, " ", v.b, " ", v.c, " ", v.d
  echo both(v, v)
  let w = v
  echo changed(w, v), " ", v.a, " ", w.a
main()
