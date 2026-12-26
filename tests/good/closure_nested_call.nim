# lengi: --leaks
# A nested proc that a closure calls by its name is not stored with the captured variables.
import std/syncio

proc once(): int =
  var n = 0
  proc inner() {.closure.} = inc n
  let outer = proc () {.closure.} = inner()
  outer()
  result = n

echo once()
