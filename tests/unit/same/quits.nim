# Ends with an exit code for one field.
import std / syncio

proc fields(line: string): seq[string] =
  result = @[]
  var one = ""
  for c in line:
    if c == ',':
      result.add one
      one = ""
    else: one.add c
  if one == "=x": quit 3
  result.add one

proc main() {.raises.} =
  let text = readAll(stdin)
  let parts = fields(text)
  echo parts.len
  for p in parts: echo "[", p, "]"

try: main()
except: quit "cannot read"
