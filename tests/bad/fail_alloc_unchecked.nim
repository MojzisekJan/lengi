# expect: null-access 24
# lengi: --fail-allocs
# Two buffers behind one destructor. Only the first allocation is checked.
import std / syncio

type
  Pair = object
    a, b: unchecked ptr UncheckedArray[int]

proc `=destroy`(x: Pair) =
  if x.a != nil: dealloc x.a
  if x.b != nil: dealloc x.b

proc `=wasMoved`(x: var Pair) =
  x.a = nil
  x.b = nil

proc initPair(n: int): Pair =
  result = Pair(a: cast[unchecked ptr UncheckedArray[int]](alloc(n * sizeof(int))), b: nil)
  if result.a == nil: return
  result.b = cast[unchecked ptr UncheckedArray[int]](alloc(n * sizeof(int)))
  for i in 0 ..< n:
    result.a[i] = i
    result.b[i] = 2 * i

proc main() =
  let p = initPair(8)
  if p.a != nil: echo p.a[3] + p.b[3]
  else: echo "no memory"

main()
