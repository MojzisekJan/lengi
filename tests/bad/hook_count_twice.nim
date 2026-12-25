# expect: broken-hook 22
# lengi: --hooks
import std / syncio

type
  Rc[T] = object
    data: unchecked ptr T
    rc: unchecked ptr int

proc `=destroy`[T](x: Rc[T]) {.noinline.} =
  if x.rc != nil:
    dec x.rc[]
    if x.rc[] == 0:
      `=destroy`(x.data[])
      dealloc x.data
      dealloc x.rc

proc `=wasMoved`[T](x: var Rc[T]) {.noinline.} =
  x.data = nil
  x.rc = nil

proc `=dup`[T](x: Rc[T]): Rc[T] {.nodestroy, noinline.} =
  result = x
  if x.rc != nil: inc x.rc[], 2

proc `=copy`[T](dest: var Rc[T]; src: Rc[T]) {.nodestroy, noinline.} =
  if src.rc != nil: inc src.rc[]
  `=destroy`(dest)
  dest.data = src.data
  dest.rc = src.rc
  discard

proc newRc[T](x: sink T): Rc[T] {.nodestroy.} =
  result = Rc[T](data: cast[unchecked ptr T](alloc0(sizeof(T))), rc: cast[unchecked ptr int](alloc(sizeof(int))))
  result.data[] = x
  result.rc[] = 1

proc keepHooks(a: var Rc[int]; b: Rc[int]) {.exportc.} =
  ## The compiler removes hooks without a caller. This proc is not called itself.
  `=wasMoved`(a)
  `=copy`(a, b)

proc main() =
  let a = newRc(5)
  var b = a
  var s = newRc("a text that is longer than a short one")
  b = newRc(6)
  b = a
  let t = s
  echo a.data[], " ", b.data[], " ", s.data[], t.data[]

main()
