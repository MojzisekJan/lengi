# Programs that std/osproc and std/os start, with their streams, exit codes and a time limit.
import std / [syncio, os, osproc, streams]

proc main() {.raises.} =
  let cat = startProcess("/bin/sh", args = ["-c", "cat; echo err >&2; exit 3"], options = {})
  write inputStream(cat), "through a pipe\n"
  close inputStream(cat)
  stdout.write readAll(outputStream(cat))
  stdout.write readAll(errorStream(cat))
  echo waitForExit(cat)
  close cat
  let sleeper = startProcess("/bin/sh", args = ["-c", "exec sleep 30"], options = {})
  echo waitForExit(sleeper, 20)
  close sleeper
  echo execShellCmd("exit 17")
  if paramCount() == 0:
    let again = startProcess(getAppFilename(), args = ["child"], options = {})
    stdout.write readAll(outputStream(again))
    echo waitForExit(again)
    close again

try: main()
except: quit "failed"
