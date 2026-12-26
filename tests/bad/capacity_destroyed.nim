# expect: out-of-bounds 17
import std/syncio
type Res = object
  id: int
proc `=wasMoved`(r: var Res) =
  r.id = 0
proc `=destroy`(r: Res) =
  if r.id != 0: echo "close ", r.id
proc main =
  var s: seq[Res] = @[]
  s.add Res(id: 1)
  s.add Res(id: 2)
  s.add Res(id: 3)
  let second = addr s[1]
  s.shrink 1
  s.add Res(id: 4)
  echo s[0].id, " ", second.id, " ", cast[ptr UncheckedArray[Res]](second)[1].id    # the last one was destroyed
main()
