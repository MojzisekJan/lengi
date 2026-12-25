{.feature: "assumeSync".}
# The child has only the thread that called fork, and its end is the end of the child.
import std / [syncio, rawthreads, assertions]
import std / posix / posix

var fds = [cint(0), cint(0)]

proc other(p: pointer) {.nimcall.} =
  var byte = 0'u8
  discard read(fds[0], addr byte, 1)

proc parent(p: pointer) {.nimcall.} =
  let pid = fork()
  if pid != Pid(0):
    var status = cint(-1)
    assert waitpid(pid, status, 0) == pid
    var byte = 0'u8
    discard write(fds[1], addr byte, 1)
    echo "status ", status

proc main() {.raises.} =
  assert pipe(addr fds[0]) == 0
  var a, b: RawThread
  create a, other, nil
  create b, parent, nil
  join b
  join a
  echo "done"

try: main()
except: quit "no thread"
