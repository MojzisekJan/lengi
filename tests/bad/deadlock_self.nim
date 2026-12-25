# expect: deadlock 10
# The lock is not reentrant.
{.feature: "assumeSync".}
import std/locks

var guard: Lock

proc inner =
  # called with the lock held
  acquire guard
  release guard

proc main =
  initLock guard
  acquire guard
  inner()
  release guard

main()
