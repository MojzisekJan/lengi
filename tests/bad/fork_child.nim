# expect: use-after-free 8
# The error is in the child, and the parent does not care about its exit code.
import std / posix / posix

let p = cast[ptr int](alloc(sizeof(int)))
if fork() == Pid(0):
  dealloc p
  p[] = 1
  exitnow(0)
var status = cint(0)
discard waitpid(Pid(-1), status, 0)
dealloc p
