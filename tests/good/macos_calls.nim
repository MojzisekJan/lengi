# system: macosx
# Folders, the clock, random bytes, the number of processors and fcntl with F_PREALLOCATE.
import std/syncio

type
  Bytes = ptr UncheckedArray[uint8]
  Store = object
    flags: uint32
    mode: cint
    offset, length, allocated: int
proc opendir(path: cstring): nil pointer {.importc: "opendir".}
proc readdir(dir: pointer): nil pointer {.importc: "readdir".}
proc closedir(dir: pointer): cint {.importc: "closedir".}
proc mkdir(path: cstring; mode: cuint): cint {.importc, header: "<sys/stat.h>".}
proc rmdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc open(path: cstring; flags: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
proc unlink(path: cstring): cint {.importc, header: "<unistd.h>".}
proc fcntl(fd, command: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc getentropy(p: pointer; n: csize_t): cint {.importc: "getentropy".}
proc machTime(): uint64 {.importc: "mach_absolute_time".}
proc machTimebase(p: pointer): cint {.importc: "mach_timebase_info".}
proc sysctl(name: cstring; old: nil pointer; size: ptr csize_t; wanted: nil pointer; n: csize_t): cint {.
  importc: "sysctlbyname".}
proc executablePath(p: pointer; size: ptr uint32): cint {.importc: "_NSGetExecutablePath".}
proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}
proc swap16(x: uint16): uint16 {.importc: "_OSSwapInt16", header: "<arpa/inet.h>".}
proc swap32(x: uint32): uint32 {.importc: "__DARWIN_OSSwapInt32", header: "<arpa/inet.h>".}

proc folder(path: string): int =
  ## The number of entries and what their names add up to, in any order.
  var path = path
  let dir = opendir(path.toCString)
  if dir == nil: return -1
  result = 0
  while true:
    let entry = readdir(dir)
    if entry == nil: break
    var i = 21
    while cast[Bytes](entry)[i] != 0'u8:
      result += int(cast[Bytes](entry)[i])
      inc i
    result += 10000
  if closedir(dir) != 0: result = -2

proc main =
  var name = "macos_calls_dir"
  var file = "macos_calls_dir/a file"
  echo mkdir(name.toCString, 0o700), " ", folder(name)
  let f = open(file.toCString, 0xA02, 0o600.cint)
  echo folder(name)
  var store = Store(flags: 4, mode: 3, offset: 0, length: 100000, allocated: 0)
  echo fcntl(f, 42, addr store), " ", store.allocated
  echo close(f), unlink(file.toCString), rmdir(name.toCString), " ", folder(name), " ", errnoPlace()[]

  var random = default(array[32, uint64])
  echo getentropy(addr random, 256), " ", random[0] != random[31]
  echo getentropy(addr random, 257), " ", errnoPlace()[]

  var base: array[2, uint32] = [0'u32, 0'u32]
  let start = machTime()
  echo machTimebase(addr base), " ", base[0], " ", base[1], " ", start > 0'u64, " ", machTime() >= start

  var key = "hw.logicalcpu"
  var count = 0'i32
  var size = csize_t(4)
  echo sysctl(key.toCString, addr count, addr size, nil, 0), " ", count > 0, " ", size
  size = 2
  echo sysctl(key.toCString, addr count, addr size, nil, 0), " ", errnoPlace()[], " ", size
  echo sysctl(key.toCString, nil, addr size, nil, 0), " ", size
  var needed {.noinit.}: csize_t
  echo sysctl(key.toCString, nil, addr needed, nil, 0), " ", needed

  let long = cast[Bytes](alloc(4096))
  var room = 4096'u32
  echo executablePath(long, addr room), " ", long[0] == uint8('/')
  room = 1
  echo executablePath(long, addr room), " ", room > 1'u32
  dealloc long
  echo swap16(0x1234'u16), " ", swap32(1'u32)

main()
