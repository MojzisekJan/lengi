# The error is in the copy that the program starts.
{.feature: "assumeSync".}
import std / [syncio, os]

proc main() {.raises.} =
  if paramCount() == 0: echo execShellCmd(paramStr(0) & " x")
  else:
    let p = cast[ptr UncheckedArray[int]](alloc0(16))
    echo p[paramCount() + 1]

try: main()
except: quit "failed"
