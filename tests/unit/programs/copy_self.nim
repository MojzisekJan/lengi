import std/syncio

type Number = object
  p: unchecked ptr int

proc `=destroy`(x: Number) =
  if x.p != nil: dealloc x.p

proc `=wasMoved`(x: var Number) = x.p = nil

proc newNumber(n: int): Number =
  result = Number(p: cast[unchecked ptr int](alloc(sizeof(int))))
  result.p[] = n

proc `=copy`(dest: var Number; src: Number) =
  `=destroy`(dest)
  `=wasMoved`(dest)
  if src.p != nil: dest = newNumber(src.p[])

proc main() =
  let x = newNumber(5)
  echo x.p[]

main()
