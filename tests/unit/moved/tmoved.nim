## Sends its stderr somewhere else before the error.
import std / posix / posix
proc cOpen(path: cstring; flags: cint): cint {.importc: "open", varargs, header: "<fcntl.h>".}
proc cDup2(a, b: cint): cint {.importc: "dup2", header: "<unistd.h>".}

proc say(text: string) =
  var s = text
  discard write(cint(2), cast[pointer](s.toCString), s.len)

say "before\n"
discard cDup2(cOpen("/dev/null", cint(1)), cint(2))
say "hidden\n"
let p = cast[ptr int](alloc0(8))
dealloc p
p[] = 1
