# expect: out-of-bounds 15
# The second part is larger than its block.
type Part = object
  place: pointer
  size: int
proc open(path: cstring; flags: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
proc readv(fd: cint; parts: ptr Part; n: cint): int {.importc: "readv".}
proc main =
  let bytes = alloc(8)
  if bytes == nil: return
  let fd = open(cstring"/dev/zero", 0)
  var parts = [Part(place: bytes, size: 4), Part(place: bytes, size: 1 shl 40)]
  discard readv(fd, addr parts[0], 1)
  discard readv(fd, addr parts[0], 2)
  discard close(fd)
  dealloc bytes
main()
