# Lines that only another process runs.
import std / [syncio, os, osproc]
import std/posix/posix
proc inChild() =
  echo "child"
proc inCopy() =
  echo "copy"
proc nowhere() =
  echo "nowhere"
if paramCount() > 0:
  if paramStr(1) == "x": inCopy()
  else: nowhere()
  quit 0
flushFile stdout
let pid = fork()
if pid == Pid(0):
  inChild()
  quit 0
var st = cint(0)
discard waitpid(pid, st, 0)
try:
  let p = startProcess(getAppFilename(), args = ["x"], options = {poParentStreams})
  echo waitForExit(p)
except: echo "failed"
