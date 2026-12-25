# lengi: --leaks
# The child has a copy of the memory. What it sends through a pipe arrives, its exit code too.
import std / [syncio, assertions]
import std / posix / posix

proc printf(format: cstring) {.importc: "printf", header: "<stdio.h>", varargs.}
proc fflush(f: nil pointer): cint {.importc: "fflush", header: "<stdio.h>".}

type Node = ref object
  value: int
  next: nil Node

proc sum(n: nil Node): int =
  result = 0
  var x = n
  while x != nil:
    result += x.value
    x = x.next

proc work(list: Node; fd: cint) =
  list.value = 100
  var total = sum(list)
  discard write(fd, addr total, sizeof(total))
  exitnow(7)

var list = Node(value: 1, next: Node(value: 2, next: nil))
var fds = [cint(0), cint(0)]
assert pipe(addr fds[0]) == 0
printf("once\n")
discard fflush(nil)

let pid = fork()
if pid == Pid(0): work list, fds[1]
discard close(fds[1])
var total = 0
echo "read ", read(fds[0], addr total, sizeof(total)), " bytes: ", total
echo "at the end: ", read(fds[0], addr total, sizeof(total))
var status = cint(0)
assert waitpid(pid, status, 0) == pid
echo "exit code ", status shr 8, ", own list ", sum(list)
echo "no child left: ", waitpid(pid, status, 0)
