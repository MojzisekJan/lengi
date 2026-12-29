# expect: broken-hook 14
# lengi: --hooks
import std / syncio

proc cPipe(ends: ptr cint): cint {.importc: "pipe", header: "<unistd.h>".}
proc cDup2(a, b: cint): cint {.importc: "dup2", header: "<unistd.h>".}
proc cClose(fd: cint): cint {.importc: "close", header: "<unistd.h>".}

type
  Socket = object
    fd: cint

proc `=destroy`(x: Socket) {.noinline.} =
  if x.fd >= 0: discard cClose(x.fd)

proc `=wasMoved`(x: var Socket) {.noinline.} =
  x.fd = cint(-1)

proc `=dup`(x: Socket): Socket {.nodestroy, noinline.} = Socket(fd: x.fd)     # wrong as well

proc `=copy`(dest: var Socket; src: Socket) {.nodestroy, noinline.} =
  if dest.fd == src.fd: return
  if dest.fd >= 0: discard cClose(dest.fd)
  dest.fd = src.fd     # wrong: both close it

proc keepHooks(a: var Socket; b: Socket) {.exportc.} =
  ## The compiler removes hooks without a caller. This proc is not called itself.
  `=wasMoved`(a)
  `=copy`(a, b)

proc main() =
  var ends = default(array[2, cint])
  discard cPipe(addr ends[0])
  let a = Socket(fd: cDup2(ends[0], cint(50)))     # the number is the same in every run
  echo a.fd

main()
