# expect: unsupported 8
import std/syncio
proc mmap(a: nil pointer; n: csize_t; prot, flags, fd: cint; off: int): pointer {.importc, header: "<sys/mman.h>".}
proc munmap(p: pointer; n: csize_t): cint {.importc, header: "<sys/mman.h>".}
proc main =
  let p = cast[ptr UncheckedArray[uint8]](mmap(nil, csize_t(32768), 3, (when defined(macosx): 0x1002 else: 34), -1, 0))
  p[16384] = 42'u8
  discard munmap(p, csize_t(16384))
  echo p[16384]
  discard munmap(addr p[16384], csize_t(16384))
main()
