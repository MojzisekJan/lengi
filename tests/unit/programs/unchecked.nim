# The compiler puts `tiny` into its caller, so the pragma cannot be checked there. `never` is not called.
import std/syncio
template noAlloc() {.pragma.}
proc tiny(s: var seq[int]) {.noAlloc.} = s.add 9
proc never(s: var seq[int]) {.noAlloc, noinline.} = s.add 8
proc last[T](s: seq[T]): T {.noAlloc, noinline.} = s[s.len - 1]
proc main(n: int) =
  var s: seq[int] = @[]
  tiny s
  echo s.len
  if n > 1: never s
  if n > 0: echo last(s)
main(0)
main(1)
