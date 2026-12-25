# expect: uninit-use 10
type Part = object
  place: pointer
  size: csize_t
proc writev(fd: cint; parts: ptr Part; n: cint): int {.importc: "writev".}
proc main =
  let bytes = alloc(8)
  cast[ptr uint32](bytes)[] = 0
  var parts = [Part(place: bytes, size: 4), Part(place: bytes, size: 8)]
  discard writev(1, addr parts[0], 2)
  dealloc bytes
main()
