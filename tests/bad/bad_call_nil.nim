# expect: bad-call 9
import std/syncio

type Handler = object
  run: unchecked proc (x: int): int {.nimcall.}

proc main =
  let h = cast[ptr Handler](alloc0(sizeof(Handler)))
  echo h.run(3)
  dealloc(h)

main()
