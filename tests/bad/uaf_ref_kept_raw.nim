# expect: use-after-free 14
import std/syncio

type Obj = ref object
  x: int

proc rawOf(n: int): ptr int =
  let o = Obj(x: n)
  result = addr o.x

proc main =
  let p = rawOf(8)
  let other = Obj(x: 9)
  echo p[]
  echo other.x

main()
