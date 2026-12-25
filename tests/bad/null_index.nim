# expect: null-access 8
import std/syncio

proc main =
  var table: unchecked ptr UncheckedArray[int32] = nil
  var sum = 0'i32
  for i in 3..5:
    sum = sum + table[i]
  echo sum

main()
