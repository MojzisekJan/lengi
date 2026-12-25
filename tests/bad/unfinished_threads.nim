# expect: unfinished-thread 10
# The first thread is joined, the second and the third one are not. The second one runs, it does not wait.
{.feature: "assumeSync".}
import std / [rawthreads, atomics]

var started = 0

proc work(arg: pointer) {.nimcall.} =
  if arg != nil:
    discard atomicFetchAdd(started, 1); while true: cpuRelax()

proc main() {.raises.} =
  let threads = cast[ptr UncheckedArray[RawThread]](alloc0(3 * sizeof(RawThread)))
  for i in 0 ..< 3: create threads[i], work, cast[pointer](i)
  join threads[0]
  while atomicLoad(started) < 2: cpuRelax()

try: main()
except: discard
