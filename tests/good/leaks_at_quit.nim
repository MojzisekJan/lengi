# lengi: --leaks
# `quit` in the middle of calls: the variables of all of them still exist, also those that nobody reads again.
import std/syncio

proc stop(own: ptr int) {.noinline.} =
  let last = cast[ptr int](alloc(8))
  last[] = own[] + 1
  echo last[]
  quit 0

proc middle(outer: ptr int) {.noinline.} =
  let own = cast[ptr int](alloc(8))
  own[] = outer[] + 1
  stop own

proc main =
  let first = cast[ptr int](alloc(8))
  first[] = 1
  middle first
  echo first[]

main()
