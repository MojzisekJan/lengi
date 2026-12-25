# Reads lines `name=value`. A value of `title` may contain %c for any character c, and one % at its end is an error in
# this program. For the tests of --inputs and `lengi fuzz`.
import std / [syncio, strutils]

type Text = object
  chars: ptr UncheckedArray[char]
  len: int

proc newText(s: string): Text =
  result = Text(chars: cast[ptr UncheckedArray[char]](alloc(s.len)), len: s.len)
  for i in 0 ..< s.len: result.chars[i] = s[i]

proc unescaped(t: Text): string =
  result = ""
  var i = 0
  while i < t.len:
    if t.chars[i] == '%': inc i
    result.add t.chars[i]
    inc i

proc main() {.raises.} =
  for line in splitLines(readAll(stdin)):
    let at = line.find('=')
    if line.len > 0 and at < 0: quit "no value: " & line
    if at == 5 and line.startsWith("title"):
      let t = newText(line.substr(at + 1))
      echo unescaped(t)
      dealloc t.chars
    elif at > 0 and line.substr(0, at - 1) == "width":
      let digits = line.substr(at + 1)
      echo "width of ", digits.len, " digits, the first is ", digits[0]

try: main()
except: quit "cannot read"
