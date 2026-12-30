## Reading and writing by the number of an open file, for what the processes of lengi tell each other, and files that
## are written whole.

import std / syncio

proc hostOpen*(path: cstring; flags: int32): int32 {.importc: "open", header: "<fcntl.h>".}
proc hostClose*(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostSeek*(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc hostRead*(fd: int32; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc hostPread*(fd: int32; p: pointer; n, offset: int): int {.importc: "pread", header: "<unistd.h>".}
proc hostWrite*(fd: int32; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostDup2*(a, b: int32): int32 {.importc: "dup2", header: "<unistd.h>".}

proc contents*(fd: int32; start = 0): string =
  ## Of a file, from the byte `start` on. The position in the file stays.
  result = ""
  var part = newString(65536)
  while true:
    let n = hostPread(fd, cast[pointer](part.toCString), part.len, start + result.len)
    if n <= 0: return
    result.add part.substr(0, n - 1)

proc writePart(fd: int32; s: var string; len: int): bool =
  ## The first `len` bytes.
  var done = 0
  while done < len:
    let n = hostWrite(fd, cast[pointer](cast[uint](s.toCString) + uint(done)), len - done)
    if n <= 0: return false
    done += n
  result = true

proc writeAll*(fd: int32; s: string): bool =
  var text = s
  result = writePart(fd, text, s.len)

proc copyAll*(source, dest: int32): bool =
  ## From the position of `source` to its end.
  var part = newString(65536)
  while true:
    let n = hostRead(source, cast[pointer](part.toCString), part.len)
    if n <= 0: return n == 0
    if not writePart(dest, part, n): return false

proc store*(file, content: string): bool =
  ## Replaces what is in the file. Also false if the disk is full, which only shows when the buffer is written.
  var f = default(File)
  if not open(f, file, fmWrite): return false
  f.write content
  flushFile f
  result = not failed(f)
  close f
