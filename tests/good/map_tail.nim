# A shared mapping of a whole page over a file of 100 bytes. The file must keep its size.
import std/syncio
proc open(path: cstring; flags: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
proc unlink(path: cstring): cint {.importc, header: "<unistd.h>".}
proc ftruncate(fd: cint; n: int): cint {.importc, header: "<unistd.h>".}
proc lseek(fd: cint; off: int; whence: cint): int {.importc, header: "<unistd.h>".}
proc mmap(a: nil pointer; n: csize_t; prot, flags, fd: cint; off: int): pointer {.importc, header: "<sys/mman.h>".}
proc munmap(a: pointer; n: csize_t): cint {.importc, header: "<sys/mman.h>".}
proc main =
  var name = "map_tail.tmp"
  let fd = open(name.toCString, (when defined(macosx): 0xA02.cint else: 0o302.cint), 0o600.cint)
  discard unlink(name.toCString)
  discard ftruncate(fd, 100)
  let p = mmap(nil, csize_t(4096), 3.cint, 1.cint, fd, 0)
  cast[ptr char](p)[] = 'A'
  discard munmap(p, csize_t(4096))
  echo lseek(fd, 0, 2.cint)
  discard close(fd)
main()
