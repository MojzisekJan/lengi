# expect: use-after-free 11
import std/syncio

proc firstOf(n: int): ptr int =
  var s = newSeq[int](n)
  s[0] = n
  result = addr s[0]

proc main =
  let p = firstOf(5)
  echo p[]

main()
