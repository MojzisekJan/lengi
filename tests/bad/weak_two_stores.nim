# expect: null-access 25
# Each thread stores to both variables. In every order of the four stores one of the threads has the last word on its
# second variable, but with relaxed stores both can lose it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var x, y: int
var seen: nil ptr int

proc first(arg: pointer) {.nimcall.} =
  atomicStore x, 1, moRelaxed
  atomicStore y, 2, moRelaxed

proc second(arg: pointer) {.nimcall.} =
  atomicStore y, 1, moRelaxed
  atomicStore x, 2, moRelaxed

proc round() {.raises.} =
  var a, b: RawThread
  create a, first, nil
  create b, second, nil
  join a
  join b
  seen = if x == 1 and y == 1: nil else: addr x
  echo cast[ptr int](seen)[]

try:
  for _ in 1..300: round()
except: echo "no thread"
