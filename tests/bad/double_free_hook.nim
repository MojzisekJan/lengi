# expect: double-free 9
import std/syncio

type Owner = object
  data: unchecked ptr int

proc `=destroy`(x: Owner) =
  if x.data != nil:
    dealloc(x.data)

proc `=wasMoved`(x: var Owner) =
  x.data = nil

proc `=copy`(dest: var Owner; src: Owner) =
  # wrong: both own the same block now
  if dest.data != src.data:
    `=destroy`(dest)
    dest.data = src.data

proc `=dup`(x: Owner): Owner {.nodestroy.} =
  result = Owner(data: x.data)

proc main =
  let a = Owner(data: cast[ptr int](alloc0(sizeof(int))))
  var b = a
  b.data[] = 4
  echo a.data[]

main()
