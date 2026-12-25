# Strings of every length around the short, medium and long form, copied, changed and compared.
import std/syncio

proc build(n: int): string =
  result = ""
  for i in 0..<n:
    result.add char(ord('a') + i mod 26)

proc main =
  for n in [0, 1, 6, 7, 8, 13, 14, 15, 16, 31, 100]:
    let s = build(n)
    var t = s
    t.add '!'
    echo s.len, " ", s, " ", t, " ", s == t, " ", s < t, " ", s == build(n)
  let literal = "a literal that is longer than the short form"
  var changed = literal
  changed[0] = 'A'
  echo literal
  echo changed

main()
