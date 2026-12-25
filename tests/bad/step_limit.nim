# expect: step-limit 7
# lengi: --max-steps:2000000
import std/syncio

proc main =
  var x = 27
  while x != 0: x = x xor 3
  echo x

main()
