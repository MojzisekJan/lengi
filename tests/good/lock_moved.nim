# A held lock that moves to another address, and a lock that is taken with tryAcquire.
{.feature: "assumeSync".}
import std / [syncio, locks]

type Guarded = object
  guard: Lock
  count: int

var a, b: Guarded

initLock a.guard
acquire a.guard
copyMem addr b, addr a, sizeof(Guarded)
release b.guard
echo tryAcquire(b.guard)
release b.guard
echo "done"
