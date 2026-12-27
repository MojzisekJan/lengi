# Nim calls a closure without captures with one argument less than its function in C has parameters.
type Callback = proc (x: int): int {.closure.}

var kept: seq[Callback]
proc keep(c: Callback) = kept.add c

block:
  keep(proc (x: int): int {.closure.} = 2 * x)
  proc triple(x: int): int {.closure.} = 3 * x
  keep triple
  var n = 1
  proc count(x: int): int {.closure.} = (inc n; x + n)
  keep count
for c in kept: echo c(4)
