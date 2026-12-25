# expect: bad-call 7
import std/syncio

proc main =
  let p = alloc0(16)
  let f = cast[proc () {.nimcall.}](p)
  f()
  echo "back"
  dealloc(p)

main()
