# expect: broken-hook 17
# lengi: --hooks
import std / syncio
from std / posix / posix import open, close, O_RDONLY

proc openFile(flags: cint): cint =
  var name = "/dev/null"
  result = open(name.toCString, flags)

type
  File1 = object
    fd: cint

proc `=destroy`(x: File1) {.noinline.} =
  if x.fd >= 0: discard close(x.fd)

proc `=wasMoved`(x: var File1) {.noinline.} =
  x.fd = cint(0)     # wrong: 0 is a descriptor too

proc `=copy`(dest: var File1; src: File1) {.error.}
proc `=dup`(x: File1): File1 {.error.}

proc keepHooks(a: var File1) {.exportc.} =
  ## The compiler removes hooks without a caller. This proc is not called itself.
  `=wasMoved`(a)

proc main() =
  let f = File1(fd: openFile(O_RDONLY))
  echo f.fd >= 0

main()
