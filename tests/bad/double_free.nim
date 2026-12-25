# expect: double-free 8
import std/syncio

proc main =
  let p = alloc0(24)
  dealloc(p)
  echo "freed once"
  dealloc(p)

main()
