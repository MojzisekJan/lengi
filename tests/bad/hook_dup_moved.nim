# expect: broken-hook 24
# lengi: --hooks
import std / syncio

type
  Blob = object
    len: int
    p: unchecked ptr UncheckedArray[int]

proc `=destroy`(x: Blob) {.noinline.} =
  if x.p != nil: dealloc x.p

proc `=wasMoved`(x: var Blob) {.noinline.} =
  x.p = nil

proc clone(x: Blob): Blob =
  result = Blob(len: x.len, p: nil)
  if x.p != nil:
    result.p = cast[unchecked ptr UncheckedArray[int]](alloc(x.len * sizeof(int)))
    copyMem result.p, x.p, x.len * sizeof(int)

proc `=dup`(x: Blob): Blob {.nodestroy, noinline.} =
  result = clone(x)
  result.p[0] = 1

proc `=copy`(dest: var Blob; src: Blob) {.nodestroy, noinline.} =
  if dest.p != src.p:
    `=destroy`(dest)
    `=wasMoved`(dest)
    dest = clone(src)

proc initBlob(n: int): Blob =
  result = Blob(len: n, p: cast[unchecked ptr UncheckedArray[int]](alloc(n * sizeof(int))))
  for i in 0 ..< n: result.p[i] = i

proc keepHooks(a: var Blob; b: Blob) {.exportc.} =
  ## The compiler removes hooks without a caller. This proc is not called itself.
  `=wasMoved`(a)
  `=copy`(a, b)

proc main() =
  let a = initBlob(4)
  var b = a
  b = initBlob(7)
  b = a
  echo a.len, " ", b.len

main()
