# expect: invalid-free 6
import std/syncio

proc release(p: ptr int) =
  echo p[]
  dealloc(p)

proc main =
  var x = 5
  release(addr x)

main()
