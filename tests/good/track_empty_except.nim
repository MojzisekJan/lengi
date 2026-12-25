# lengi: --track:1
## An empty `except` before a label. `--track` looks at the end of every scope.
import std/syncio

proc risky(x: int): int {.raises.} =
  if x > 1: raise ValueError
  result = x

proc work(n: int) =
  var s = ""
  try:
    s = $risky(n)
  except:
    discard
  echo "got ", s

work 1
work 2
