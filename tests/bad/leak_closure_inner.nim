# expect: leak 6
# A closure that another closure of the same proc captures.
import std/syncio

proc make(): proc (): int {.closure.} =
  var n = 1
  let inner = proc (): int {.closure.} =
    result = n
  result = proc (): int {.closure.} =
    result = inner() + 1

proc main =
  let f = make()
  echo f()

main()
