# Closures share and outlive the variables they capture.
import std/syncio

proc counter(start: int): (proc (): int {.closure.}) =
  var count = start
  result = proc (): int {.closure.} =
    inc count
    return count

proc twice(f: proc (x: int): int {.closure.}; x: int): int = f(f(x))

proc plain(x: int): int = x * 3

proc main =
  let a = counter(0)
  let b = counter(10)
  echo a(), " ", a(), " ", b(), " ", a()
  var log = ""
  let note = proc (x: int): int {.closure.} =
    log.add 'x'
    return x + log.len
  echo twice(note, 1), " ", log
  echo twice(plain, 2)
  var all: seq[proc (x: int): int {.closure.}] = @[]
  for i in 0..2:
    all.add note
  var x = 0
  for f in all: x = f(x)
  echo x, " ", log.len

main()
