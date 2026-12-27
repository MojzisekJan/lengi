# As file_old.nim, but 0 is no digit.
import std / [syncio, cmdline]

proc main() {.raises.} =
  let text = readFile(paramStr(1))
  var digits = 0
  for c in text:
    if c in {'1'..'9'}: inc digits
  echo digits

try: main()
except: quit "cannot read"
