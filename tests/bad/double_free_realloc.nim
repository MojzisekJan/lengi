# expect: double-free 9
import std/syncio

proc main =
  let p = alloc0(16)
  let q = realloc(p, 4096)
  echo "moved"
  dealloc(q)
  dealloc(p)

main()
