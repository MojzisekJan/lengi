# expect: invalid-free 7
import std/syncio

proc main =
  let s = cstring"static text"
  echo s
  dealloc(cast[pointer](s))

main()
