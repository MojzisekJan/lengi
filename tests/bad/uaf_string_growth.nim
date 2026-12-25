# expect: use-after-free 10
import std/syncio

proc main =
  var s = "a string that is too long for the short form"
  s.add '!'
  let raw = cast[ptr UncheckedArray[char]](readRawData(s))
  for i in 0..500:
    s.add 'x'
  echo raw[0]
  echo s.len

main()
