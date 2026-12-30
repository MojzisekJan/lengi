## The files behind mappings that are longer than their file. The pages behind the last byte of the file cannot be used
## until it grows.

import platform, values

type
  MappedFile* = object
    id*: AllocId
    fd*: int32         ## of lengi, the program may close its own
    offset*: int       ## of the mapping in the file

const StatSize = 144

proc hostFstat(fd: int32; buf: pointer): int32 {.importc: "fstat", header: "<sys/stat.h>".}
proc hostPread(fd: int32; buf: pointer; n, off: int): int {.importc: "pread", header: "<unistd.h>".}

proc usableSize*(fd: int32; offset: int): int =
  ## How much of a mapping can be used. Only a regular file has an end.
  const Regular = 0o100000'u16
  var s = default(array[StatSize, uint8])
  if hostFstat(fd, addr s[0]) != 0'i32: return high(int)
  let mode = cast[ptr uint16](addr s[ModeInStat])[]
  if (mode and 0o170000'u16) != Regular: return high(int)
  let size = max(0, cast[ptr int](addr s[SizeInStat])[] - offset)
  result = if size > high(int) - PageSize: high(int) else: (size + PageSize - 1) div PageSize * PageSize

proc content*(f: MappedFile; start, size: int): seq[uint8] =
  ## Zeros where the file has no bytes.
  result = newSeq[uint8](size)
  var got = 0
  while got < size:
    let n = hostPread(f.fd, cast[pointer](addr result[got]), size - got, f.offset + start + got)
    if n <= 0: return
    got += n
