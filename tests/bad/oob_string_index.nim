# expect: out-of-bounds 9
import std/syncio

proc main =
  let s = "forty two characters are stored in a block"
  let p = cast[ptr UncheckedArray[char]](readRawData(s))
  var spaces = 0
  for i in 0..60:
    if p[i] == ' ':
      inc spaces
  echo spaces

main()
