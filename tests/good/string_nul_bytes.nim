# A zero byte inside of a string is data, and the short form has unused bytes behind the text.
import std/syncio

proc main =
  var s = "ab"
  s.add '\0'
  s.add "cd"
  echo s.len, " ", ord(s[2]), " ", s == "ab"
  let parts = @["x", "", "a\0b", "longer than the short form\0"]
  var total = 0
  for p in parts:
    total = total + p.len
  echo total

main()
