# Limits, used resources, the file system, whole paths and the name of the machine.
import std/syncio

type Room = array[512, uint64]
proc getrlimit(what: cint; p: ptr array[2, uint64]): cint {.importc: "getrlimit".}
proc setrlimit(what: cint; p: ptr array[2, uint64]): cint {.importc: "setrlimit".}
proc getrusage(who: cint; p: pointer): cint {.importc: "getrusage".}
proc statvfs(path: cstring; p: pointer): cint {.importc: "statvfs".}
proc fstatvfs(fd: cint; p: pointer): cint {.importc: "fstatvfs".}
proc getpagesize(): cint {.importc: "getpagesize".}
proc gethostname(name: pointer; n: csize_t): cint {.importc: "gethostname".}
proc realpath(path: cstring; room: nil pointer): nil cstring {.importc: "realpath".}
proc mkdtemp(path: pointer): nil cstring {.importc: "mkdtemp".}
proc rmdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc truncate(path: cstring; n: int): cint {.importc: "truncate".}
proc free(p: pointer) {.importc, header: "<stdlib.h>".}

const Files = cint(when defined(macosx): 8 else: 7)

proc main =
  var limits = [0'u64, 0'u64]
  echo getrlimit(Files, addr limits), " ", limits[0] > 0'u64, " ", limits[1] >= limits[0]
  limits[0] = 200
  echo setrlimit(Files, addr limits), " ", getrlimit(Files, addr limits), " ", limits[0], " ",
    getrlimit(99, addr limits)
  var room = default(Room)
  echo getrusage(0, addr room), " ", room[0] < 1000'u64, " ", (room[1] and 0xffffffff'u64) < 1_000_000'u64, " ",
    getrusage(77, addr room)
  echo statvfs(cstring"/", addr room), " ", room[0] >= 512'u64, " ", fstatvfs(-1, addr room), " ",
    statvfs(cstring"/no such place", addr room)
  echo getpagesize(), " ", gethostname(addr room, 256)

  let whole = realpath(cstring"/usr/../", nil)
  if whole != nil:
    echo $cast[cstring](whole)
    free(cast[pointer](whole))
  echo realpath(cstring"/no such place", nil) == nil
  var name = default(array[32, char])
  var i = 0
  for c in "c_limits_XXXXXX":
    name[i] = c
    inc i
  echo mkdtemp(addr name) != nil, " ", name[8], " ", name[14] != '\0', " ", rmdir(cast[cstring](addr name))
  echo truncate(cstring"/no such place", 0)

main()
