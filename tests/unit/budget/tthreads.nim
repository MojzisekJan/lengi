# The threads take turns in the same order in every run.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  guard: Lock
  texts: seq[string] = @[]

proc work(arg: pointer) {.nimcall.} =
  for i in 1 .. 50:
    acquire guard
    texts.add "the text with the number " & $i
    release guard

proc main() {.raises.} =
  var threads: array[3, RawThread] = default(array[3, RawThread])
  initLock guard
  for i in 0 ..< 3: create threads[i], work, nil
  for i in 0 ..< 3: join threads[i]
  echo texts.len

try: main()
except: quit "no thread"
