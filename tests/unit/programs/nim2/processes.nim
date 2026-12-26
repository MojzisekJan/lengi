# Programs that std/osproc starts.
import std / [osproc, streams, strtabs]

echo execCmdEx("echo out; echo err >&2; exit 3")
let cat = startProcess("cat", options = {poUsePath})
cat.inputStream.write "through a pipe\n"
cat.inputStream.close
echo cat.outputStream.readAll, cat.waitForExit
cat.close
echo execProcess("/bin/sh", args = ["-c", "echo $WORD; pwd"], workingDir = "/", env = newStringTable({"WORD": "value"}), options = {})
try: discard startProcess("/no/such/program")
except OSError: echo "no such program"
