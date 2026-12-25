# A program that starts itself again through `paramStr(0)`, with the shell and with exec.
{.feature: "assumeSync".}
import std / [syncio, os, osproc, streams]

proc main() {.raises.} =
  if paramCount() > 0:
    echo "copy: ", paramStr(1)
    quit 3
  let p = startProcess(paramStr(0), args = ["two words"], options = {})
  stdout.write readAll(outputStream(p))
  echo waitForExit(p)
  close p
  flushFile stdout
  echo execShellCmd("'" & paramStr(0) & "' shell")

try: main()
except: quit "failed"
