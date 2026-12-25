## Hooks that the compiler would inline, and a `=copy` that nobody calls and that destroys the source of a self-assignment.
type Hooked* = object
  p: unchecked ptr int

proc `=destroy`(x: Hooked) =
  if x.p != nil: dealloc x.p

proc `=wasMoved`(x: var Hooked) = x.p = nil

proc newHooked*(n: int): Hooked =
  result = Hooked(p: cast[unchecked ptr int](alloc(sizeof(int))))
  result.p[] = n

proc `=copy`(dest: var Hooked; src: Hooked) =
  `=destroy`(dest)
  `=wasMoved`(dest)
  if src.p != nil: dest = newHooked(src.p[])

proc value*(x: Hooked): int = x.p[]
