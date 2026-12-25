import std/syncio

proc main =
  var scores = @[10, 20, 30]
  let last = addr scores[2]
  scores.add 40
  echo last[]

main()
