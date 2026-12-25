## Types with hooks: an object that owns a heap cell, and a generic one that owns a value of any type.
import std / strutils
import world

const Destroy = """

proc `=destroy`*(x: $N) =
  let c = x.cell
  if c != nil:
    order = mix(order, uint64(c[]))
    c[] = -7
    dealloc(c)
    dec live
"""

const DestroyWithTry = """

proc quiet(id: int) =
  try:
    if id mod 3 == 0: raise ValueError
    order = mix(order, 1'u64)
  except: order = mix(order, 2'u64)

proc `=destroy`*(x: $N) =
  let c = x.cell
  if c != nil:
    quiet(c[])
    c[] = -7
    dealloc(c)
    dec live
"""

const Rest = """

proc `=wasMoved`*(x: var $N) = x.cell = nil

proc `=copy`*(d: var $N; x: $N) =
  if d.cell == x.cell: return
  `=destroy`(d)
  `=wasMoved`(d)
  d.id = x.id
  let c = x.cell
  if c != nil: d.cell = cellOf(c[])
"""

const Dup = """

proc `=dup`*(x: $N): $N =
  result = $N(cell: nil, id: x.id)
  let c = x.cell
  if c != nil: result.cell = cellOf(c[])
"""

const Sink = """

proc `=sink`*(d: var $N; x: $N) =
  `=destroy`(d)
  `=wasMoved`(d)
  d.id = x.id
  d.cell = x.cell
"""

proc hookDecl*(g: Gen; name: string): string =
  ## Any use after the end or a double free shows in `live` or in the values.
  result = """
type $N* = object
  cell*: nil ptr int
  id*: int

proc cellOf*(id: int): ptr int =
  result = cast[ptr int](alloc(sizeof(int)))
  result[] = id
  inc live

proc make$N*(id: int): $N = $N(cell: cellOf(id), id: id)
"""
  # The destructor may run while an exception is on its way.
  result.add (if g.has("raise") and g.chance(40): DestroyWithTry else: Destroy)
  result.add Rest
  if g.chance(70): result.add Dup
  if g.chance(40): result.add Sink
  result.add """

proc ck*(x: $N): uint64 =
  let c = x.cell
  result = uint64(x.id)
  if c != nil: result = mix(result, uint64(c[]))
"""
  result = result.replace("$N", name)

const OwnedDecl* = """

type Owned*[T] = object
  p*: nil ptr T

proc `=destroy`*[T](x: Owned[T]) =
  let p = x.p
  if p != nil:
    `=destroy`(p[])
    dealloc(p)
    dec live

proc `=wasMoved`*[T](x: var Owned[T]) = x.p = nil

proc owned*[T](x: sink T): Owned[T] =
  let p = cast[ptr T](alloc0(sizeof(T)))
  p[] = x
  inc live
  result = Owned[T](p: p)

proc `=dup`*[T](x: Owned[T]): Owned[T] =
  let p = x.p
  result = if p != nil: owned(p[]) else: Owned[T](p: nil)

proc `=copy`*[T](d: var Owned[T]; x: Owned[T]) =
  if d.p == x.p: return
  let p = x.p
  var q = if p != nil: owned(p[]) else: Owned[T](p: nil)
  swap(d, q)
"""

proc ownedCk*(name: string): string =
  "proc ck*(x: " & name & "): uint64 =\n  let p = x.p\n  result = if p != nil: ck(p[]) + 6'u64 else: 4'u64\n"
