# The entries of a folder and the names of the system, with the structs of the C headers.
import std/syncio

type
  Dirent {.importc: "struct dirent", header: "<dirent.h>".} = object
    d_name: array[when defined(macosx): 1024 else: 256, char]
  Utsname {.importc: "struct utsname", header: "<sys/utsname.h>".} = object
    sysname, release: array[when defined(macosx): 256 else: 65, char]

proc opendir(path: cstring): nil pointer {.importc, header: "<dirent.h>".}
proc readdir(dir: pointer): nil ptr Dirent {.importc, header: "<dirent.h>".}
proc closedir(dir: pointer): cint {.importc, header: "<dirent.h>".}
proc mkdir(path: cstring; mode: cuint): cint {.importc, header: "<sys/stat.h>".}
proc rmdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc uname(names: ptr Utsname): cint {.importc, header: "<sys/utsname.h>".}

proc entries(path: string): int =
  var path = path
  let dir = opendir(path.toCString)
  if dir == nil: return -1
  result = 0
  while true:
    let entry = readdir(dir)
    if entry == nil: break
    if entry.d_name[0] == '.': inc result
    else: result += 100
  if closedir(dir) != 0: result = -2

proc main =
  var name = "c_folders_dir"
  var inside = "c_folders_dir/inside"
  echo mkdir(name.toCString, 0o700), " ", entries(name)
  echo mkdir(inside.toCString, 0o700), " ", entries(name)
  echo rmdir(inside.toCString), rmdir(name.toCString), " ", entries(name)
  var names = default(Utsname)
  echo uname(addr names), " ", names.sysname[0] == (when defined(macosx): 'D' else: 'L'), " ", names.release[0] != '\0'

main()
