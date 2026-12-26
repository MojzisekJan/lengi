# expect: bad-call 11
{.feature: "assumeSync".}
import std / [syncio, locks]

var guard: Lock

proc add(total: var int; n: int) =
  if n > 0:
    acquire guard
    total = total + n
  release guard

initLock guard
var total = 0
add total, 1
add total, 0
echo total
