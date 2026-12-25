# expect: bad-call 6
# The list of arguments must end with nil.
import std/syncio
proc cExecl(path, arg: cstring): cint {.importc: "execl", varargs, header: "<unistd.h>".}

echo cExecl("/bin/echo", "echo", cstring"hello")
