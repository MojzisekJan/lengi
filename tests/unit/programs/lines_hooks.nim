import std/syncio
type
  Buf = object
    p: nil ptr int
  Pair = object
    a, b: string
  Never = object
    s: seq[string]
proc `=destroy`(x: Buf) =
  if x.p != nil:
    dealloc x.p
proc `=wasMoved`(x: var Buf) =
  x.p = nil
proc `=copy`(d: var Buf; s: Buf) =
  d.p = nil
proc make(): Buf =
  result = Buf(p: cast[ptr int](alloc(8)))
proc pairs2(n: int): Pair =
  if n > 3:
    let q = Never(s: @["1"])
    echo q.s.len
  for i in 0 ..< n:
    if i == 7: continue
    if i == 8: break
    discard
  result = Pair(a: "x", b: "y")
block:
  let b = make()
  echo b.p != nil
var ps = @[pairs2(2)]
echo ps[0].a
if ps.len != 1: quit "wrong"
case ps.len
of 0: echo "none"
of 1: echo "one"
else: discard
