# lengi: known step-limit, only with a limit
import std/syncio

proc main =
  var sum = 0
  for i in 1 .. 200_000: sum = (sum + i) and 0xffff
  echo sum

main()
