# expect: unsupported 5
# system: linux
import std/syncio
proc syscall(n: clong): clong {.importc, varargs, header: "<unistd.h>".}
echo int(syscall(clong(39))) > 0   # getpid
