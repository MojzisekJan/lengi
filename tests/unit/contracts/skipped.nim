## Clauses that cannot be tested, and one that has an effect.
import std / syncio
{.feature: "externalProofs".}
{.feature: "assumeSync".}

var counted = 0

proc count(x: int): bool =
  inc counted
  result = x >= 0

proc grow(x: var int): bool =
  inc x
  result = true

proc plain(x: int): int {.requires: count(x).} = x

proc changes(x: var int) {.ensures: grow(x).} = inc x

proc use(n: int) =
  echo plain(n)
  var a = n
  changes a
  echo a
use 1
use 2
echo counted
