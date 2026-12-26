# A recursive lock is released as often as it was taken.
{.feature: "assumeSync".}
import std / [syncio, rlocks]

var often: RLock
initRLock often
acquire often
acquire often
release often
release often
echo tryAcquire(often)
release often
echo "done"
