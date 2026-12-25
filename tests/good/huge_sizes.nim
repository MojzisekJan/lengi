# Sizes that are far larger than what the C library then reads or writes.
{.feature: "assumeSync".}
import std/syncio

proc strcmp(a, b: ptr char): cint {.importc: "strcmp", header: "<string.h>".}
proc getcwd(buf: ptr char; size: csize_t): nil ptr char {.importc: "getcwd", header: "<unistd.h>".}
proc readlink(path: cstring; buf: ptr char; n: csize_t): clong {.importc: "readlink", header: "<unistd.h>".}
proc open(path: cstring; flags: cint): cint {.importc: "open", header: "<fcntl.h>".}
proc close(fd: cint): cint {.importc: "close", header: "<unistd.h>".}
proc mmap(place: nil pointer; size: csize_t; prot, flags, fd: cint; offset: clong): pointer {.importc: "mmap",
  header: "<sys/mman.h>".}

proc main() =
  let a = cast[ptr UncheckedArray[char]](alloc(3))
  let b = cast[ptr UncheckedArray[char]](alloc(8))
  a[0] = 'a'
  a[1] = 'b'
  a[2] = 'c'
  b[0] = 'a'
  b[1] = 'z'
  # neither has a zero, but the second letters differ
  echo strcmp(addr a[0], addr b[0]) < 0, " ", strcmp(addr b[0], addr a[0]) > 0
  dealloc a
  dealloc b

  let path = cast[ptr UncheckedArray[char]](alloc(4096))
  echo getcwd(addr path[0], high(csize_t)) != nil, " ", path[0]
  echo readlink(cstring"/proc/self/exe", addr path[0], high(csize_t))
  dealloc path

  let wrong = cast[int](mmap(nil, csize_t(4096), cint(1), cint(2), cint(987), clong(0)))
  echo wrong
  let fd = open(cstring"/etc/passwd", cint(0))
  let bytes = cast[ptr UncheckedArray[char]](mmap(nil, csize_t(1 shl 24), cint(1), cint(2), fd, clong(0)))
  echo bytes[0] != '\0'
  echo cast[int](mmap(nil, csize_t(100), cint(1), cint(2), fd, clong(100)))   # inside a page
  discard close(fd)

main()
