# expect: write-to-const 7
# A mapping without write permission.
import std/syncio
proc mmap(a: nil pointer; n: csize_t; prot, flags, fd: cint; off: int): pointer {.importc, header: "<sys/mman.h>".}
proc main =
  let p = cast[ptr int](mmap(nil, csize_t(4096), 1.cint, (when defined(macosx): 0x1002.cint else: 0x22.cint), -1.cint, 0))
  p[] = 5
  echo p[]
main()
