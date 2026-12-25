# realloc to 0 bytes gives an empty block, not nil.
import std/syncio
proc main =
  let p = alloc(16)
  let q = realloc(p, 0)
  echo q == nil
  dealloc(q)
main()
