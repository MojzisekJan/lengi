# expect: uninit-use 7
import std/[syncio, atomics]

proc main =
  var x {.noinit.}: int
  let p = addr x
  echo atomicFetchAdd(p[], 1)

main()
