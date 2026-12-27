# As old.nim, but an empty field at the end is lost.
import std / syncio

proc fields(line: string): seq[string] =
  result = @[]
  var one = ""
  for c in line:
    if c == ',':
      result.add one
      one = ""
    else: one.add c
  if one.len > 0 or result.len == 0: result.add one

proc main() {.raises.} =
  let text = readAll(stdin)
  let parts = fields(text)
  echo parts.len
  for p in parts: echo "[", p, "]"

try: main()
except: quit "cannot read"
