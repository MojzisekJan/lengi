# mmap of 0 bytes fails with EINVAL (22).
import std/syncio
proc mmap(a: nil pointer; n: csize_t; prot, flags, fd: cint; off: int): pointer {.importc, header: "<sys/mman.h>".}
when defined(macosx):
  proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}
else:
  proc errnoPlace(): ptr cint {.importc: "__errno_location", header: "<errno.h>".}
proc main =
  errnoPlace()[] = 0.cint
  echo cast[int](mmap(nil, csize_t(0), 3.cint, (when defined(macosx): 0x1002.cint else: 0x22.cint), -1.cint, 0)), " ", errnoPlace()[]
main()
