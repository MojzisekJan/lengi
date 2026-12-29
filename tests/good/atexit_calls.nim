# exit: 7
proc atexit(f: proc() {.cdecl.}): cint {.importc, header: "<stdlib.h>".}
proc cexit(x: cint) {.importc: "exit", header: "<stdlib.h>".}
proc write(fd: cint; p: cstring; n: csize_t): int {.importc, header: "<unistd.h>".}
proc done() {.cdecl.} =
  discard write(1, cstring("A"), csize_t(1))
  discard write(1, cstring("B"), csize_t(1))
discard atexit(done)
cexit(7)
