# expect: leak 10
# The closure is in a seq of the object that it captures.
import std/syncio
type
  Emitter = ref object
    count: int
    handlers: seq[proc () {.closure.}]

proc setup(): Emitter =
  let e = Emitter(count: 0, handlers: @[])
  e.handlers.add proc () {.closure.} =
    inc e.count
  result = e

proc main =
  let e = setup()
  for i in 0 ..< e.handlers.len: e.handlers[i]()
  echo e.count

main()
