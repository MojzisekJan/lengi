# expect: use-after-free 10
import std/syncio

proc main =
  var p: unchecked ptr int = nil
  for i in 1..3:
    var local = i * 10
    if i == 2: p = addr local
    inc local
  echo p[]

main()
