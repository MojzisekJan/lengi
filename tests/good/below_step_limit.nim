# lengi: --max-steps:200000
# The loop needs about half of the steps that are allowed.
import std/syncio

proc main =
  var sum = 0
  for i in 1 .. 100_000: sum = (sum + i) and 0xffff
  echo sum

main()
