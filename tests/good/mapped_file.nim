# A shared mapping writes to the file, a private one does not.
import std/syncio

type Bytes = ptr UncheckedArray[char]

proc open(path: cstring; flags: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
proc unlink(path: cstring): cint {.importc, header: "<unistd.h>".}
proc ftruncate(fd: cint; n: int): cint {.importc, header: "<unistd.h>".}
proc pread(fd: cint; p: pointer; n: csize_t; off: int): int {.importc, header: "<unistd.h>".}
proc mmap(a: nil pointer; n: csize_t; prot, flags, fd: cint; off: int): pointer {.importc, header: "<sys/mman.h>".}
proc munmap(a: pointer; n: csize_t): cint {.importc, header: "<sys/mman.h>".}
when defined(macosx):
  proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}
else:
  proc errnoPlace(): ptr cint {.importc: "__errno_location", header: "<errno.h>".}

const
  Prot = 3.cint       # read and write
  Shared = 1.cint
  Private = 2.cint
  Anonymous = when defined(macosx): 0x1000.cint else: 0x20.cint
  Create = when defined(macosx): 0x200.cint else: 0o100.cint

proc main =
  var name = "mapped_file.txt"
  let f = open(name.toCString, 2.cint or Create, 0o600.cint)
  echo ftruncate(f, 32768)
  let a = cast[Bytes](mmap(nil, csize_t(20000), Prot, Shared, f, 0))
  let b = cast[Bytes](mmap(nil, csize_t(100), Prot, Shared, f, 16384))
  echo ord(a[0]), ord(a[19999]), ord(b[0])
  a[0] = 'a'
  a[16383] = 'z'
  echo munmap(cast[pointer](a), csize_t(20000))
  b[99] = 'b'
  # the size counts in whole pages
  echo munmap(cast[pointer](b), csize_t(4096))
  var c = '?'
  for off in [0, 1, 16383, 16384 + 99]:
    echo off, " ", pread(f, cast[pointer](addr c), csize_t(1), off), " ", ord(c)
  let p = cast[Bytes](mmap(nil, csize_t(16384), Prot, Private, f, 0))
  echo p[0], p[16383]
  p[0] = 'n'
  echo munmap(cast[pointer](p), csize_t(16384))
  echo pread(f, cast[pointer](addr c), csize_t(1), 0), " ", c
  let z = cast[Bytes](mmap(nil, csize_t(10000), Prot, Private or Anonymous, -1, 0))
  z[9999] = 'e'
  echo ord(z[0]), z[9999], " ", munmap(cast[pointer](z), csize_t(12288))
  echo close(f), " ", unlink(name.toCString)
  echo cast[int](mmap(nil, csize_t(4096), Prot, Private, f, 0)), " ", errnoPlace()[]

main()
