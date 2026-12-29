# exit: 7
# A program may end with an exit code of its own.
import std/syncio

proc main =
  var s = "on the heap, because it is a rather long text"
  s.add '.'
  echo s
  quit(7)

main()
