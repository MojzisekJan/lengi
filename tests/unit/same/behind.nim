# Reads one byte too many if the text begins with a minus.
import std / syncio

proc count(p: ptr UncheckedArray[char]; len: int): int =
  result = 1
  let last = if len > 0 and p[0] == '-': len else: len - 1
  for i in 0 .. last:
    if p[i] == ',': inc result

proc main() {.raises.} =
  let text = readAll(stdin)
  let p = cast[ptr UncheckedArray[char]](alloc(text.len))
  for i in 0 ..< text.len: p[i] = text[i]
  discard count(p, text.len)
  dealloc p
  var one = ""
  var parts: seq[string] = @[]
  for c in text:
    if c == ',':
      parts.add one
      one = ""
    else: one.add c
  parts.add one
  echo parts.len
  for p in parts: echo "[", p, "]"

try: main()
except: quit "cannot read"
