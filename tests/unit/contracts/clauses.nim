## Clauses that call procs with contracts, and contracts in and around anonymous procs.
import std / [syncio, cmdline]
{.feature: "externalProofs".}
{.feature: "assumeSync".}

proc isPositive(x: int): bool {.requires: x > -100.} = x > 0

proc root(x: int): int {.requires: isPositive(x).} = x div 2

proc grow(x: var int): bool =
  inc x
  result = true

proc apply(f: proc (x: int): int {.closure.}; x: int): int = f(x)

proc main() =
  let what = if paramCount() > 0: paramStr(1) else: ""
  let next = proc (x: int): int {.closure.} =
    {.assume: x < 10.}
    result = x + 1
  var n = paramCount()
  {.assume: grow(n).}
  echo n, " ", apply(next, 3), " ", root(4)
  if what == "assume": echo apply(next, n + 30)
  if what == "clause": echo root(-199 - n)
main()
