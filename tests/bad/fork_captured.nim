# expect: use-after-free 14
# The child sends its stderr somewhere else, as in every call that captures the output of a program.
import std/syncio
import std/posix/posix

proc cOpen(path: cstring; flags: cint): cint {.importc: "open", varargs, header: "<fcntl.h>".}
proc cDup2(a, b: cint): cint {.importc: "dup2", header: "<unistd.h>".}

let pid = fork()
if pid == Pid(0):
  discard cDup2(cOpen("/dev/null", cint(1)), cint(2))
  let p = cast[ptr int](alloc0(8))
  dealloc p
  echo p[]
  exitnow(0)
var status = cint(0)
discard waitpid(pid, status, 0)
