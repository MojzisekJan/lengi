# Files through the C functions: positions, results of failed calls, names, folders.
import std/syncio

type Bytes = ptr UncheckedArray[char]

proc open(path: cstring; flags: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
proc write(fd: cint; p: pointer; n: csize_t): int {.importc, header: "<unistd.h>".}
proc read(fd: cint; p: pointer; n: csize_t): int {.importc, header: "<unistd.h>".}
proc pread(fd: cint; p: pointer; n: csize_t; off: int): int {.importc, header: "<unistd.h>".}
proc pwrite(fd: cint; p: pointer; n: csize_t; off: int): int {.importc, header: "<unistd.h>".}
proc lseek(fd: cint; off: int; whence: cint): int {.importc, header: "<unistd.h>".}
proc ftruncate(fd: cint; n: int): cint {.importc, header: "<unistd.h>".}
proc fsync(fd: cint): cint {.importc, header: "<unistd.h>".}
proc isatty(fd: cint): cint {.importc, header: "<unistd.h>".}
proc unlink(path: cstring): cint {.importc, header: "<unistd.h>".}
proc rename(a, b: cstring): cint {.importc, header: "<stdio.h>".}
proc remove(path: cstring): cint {.importc, header: "<stdio.h>".}
proc access(path: cstring; mode: cint): cint {.importc, header: "<unistd.h>".}
proc mkdir(path: cstring; mode: uint32): cint {.importc, header: "<sys/stat.h>".}
proc rmdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc chdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc getcwd(p: pointer; n: csize_t): nil pointer {.importc, header: "<unistd.h>".}
proc stat(path: cstring; dest: pointer): cint {.importc, header: "<sys/stat.h>".}
proc lstat(path: cstring; dest: pointer): cint {.importc, header: "<sys/stat.h>".}
proc fstat(fd: cint; dest: pointer): cint {.importc, header: "<sys/stat.h>".}
proc readlink(path: cstring; p: pointer; n: csize_t): int {.importc, header: "<unistd.h>".}
when defined(macosx):
  proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}
else:
  proc errnoPlace(): ptr cint {.importc: "__errno_location", header: "<errno.h>".}
proc symlink(target, path: cstring): cint {.importc, header: "<unistd.h>".}

const
  ReadWrite = 2.cint
  Create = when defined(macosx): 0x200.cint else: 0o100.cint
  Exclusive = when defined(macosx): 0x800.cint else: 0o200.cint
  Size = when defined(macosx): 12 else: 6   ## of the file, its place in a struct stat

proc show(p: Bytes; n: int) =
  for i in 0 ..< n: stdout.write p[i]
  stdout.write "|\n"

proc main =
  var name = "c_files_a.txt"
  var other = "c_files_b.txt"
  var folder = "c_files_dir"
  var up = ".."
  var text = "0123456789"
  let f = open(name.toCString, ReadWrite or Create or Exclusive, 0o600.cint)
  echo f >= 0, " ", write(f, cast[pointer](text.toCString), csize_t(10))
  # exactly as big as what is read
  let p = cast[Bytes](alloc0(4))
  echo lseek(f, 7, 0), " ", read(f, cast[pointer](p), csize_t(4))
  show p, 3
  echo read(f, cast[pointer](p), csize_t(4)), " ", lseek(f, -2, 1), " ", lseek(f, 0, 2)
  echo pread(f, cast[pointer](p), csize_t(4), 2), " ", lseek(f, 0, 1)
  show p, 4
  echo pwrite(f, cast[pointer](p), csize_t(2), 12), " ", lseek(f, 0, 2)
  echo ftruncate(f, 5), " ", lseek(f, 0, 2), " ", fsync(f), " ", isatty(f)
  var info = default(array[18, int])
  echo fstat(f, addr info), " ", info[Size]
  info[Size] = 0
  echo stat(name.toCString, addr info), " ", info[Size]
  info[Size] = 0
  echo lstat(name.toCString, addr info), " ", info[Size]
  info[Size] = 77
  echo stat(other.toCString, addr info), " ", errnoPlace()[], " ", info[Size]
  echo close(f), " ", close(f), " ", errnoPlace()[]
  echo open(name.toCString, ReadWrite or Create or Exclusive, 0o600.cint), " ", errnoPlace()[]
  echo access(name.toCString, 0), " ", access(name.toCString, 6), " ", access(name.toCString, 1), " ", access(other.toCString, 0)
  echo rename(name.toCString, other.toCString), " ", access(name.toCString, 0), " ", access(other.toCString, 0)
  echo mkdir(folder.toCString, 0o700), " ", mkdir(folder.toCString, 0o700), " ", errnoPlace()[]
  echo rmdir(other.toCString), " ", errnoPlace()[], " ", unlink(folder.toCString) != 0
  # the working folder, also through a link; the block has room for exactly the name
  let long = cast[Bytes](alloc0(4096))
  let link = cast[Bytes](alloc0(4096))
  echo chdir(folder.toCString), " ", getcwd(cast[pointer](long), csize_t(4096)) == cast[pointer](long)
  var n = 0
  while long[n] != '\0': inc n
  show cast[Bytes](addr long[n - 11]), 11
  let exact = cast[Bytes](alloc0(n + 1))
  echo getcwd(cast[pointer](exact), csize_t(n)) == nil, " ", errnoPlace()[], " ", getcwd(cast[pointer](exact), csize_t(n + 1)) != nil
  var cwdLink = "cwd"
  echo symlink(cast[cstring](long), cwdLink.toCString)
  let m = readlink(cwdLink.toCString, cast[pointer](link), csize_t(4096))
  var same = m == n
  for i in 0 ..< n:
    if link[i] != long[i] or exact[i] != long[i]: same = false
  echo same, " ", readlink(cwdLink.toCString, cast[pointer](p), csize_t(4)), " ", readlink(up.toCString, cast[pointer](p), csize_t(4))
  echo unlink(cwdLink.toCString)
  echo chdir(up.toCString), " ", rmdir(folder.toCString), " ", remove(other.toCString), " ", access(other.toCString, 0)
  dealloc(cast[pointer](long))
  dealloc(cast[pointer](link))
  dealloc(cast[pointer](exact))
  dealloc(cast[pointer](p))

main()
