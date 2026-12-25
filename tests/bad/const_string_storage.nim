# expect: write-to-const 8
import std/syncio

proc main =
  # a long literal is shared, its characters are in read only memory
  let s = "a literal that does not fit into the short form"
  let p = cast[ptr UncheckedArray[char]](readRawData(s))
  p[0] = 'A'
  echo s

main()
