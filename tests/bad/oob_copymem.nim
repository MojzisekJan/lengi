# expect: out-of-bounds 7
import std/syncio

proc main =
  let words = @[1'i32, 2'i32, 3'i32]
  var copy = newSeq[int32](4)
  copyMem(addr copy[0], addr words[0], 4 * sizeof(int32))
  echo copy[0]

main()
