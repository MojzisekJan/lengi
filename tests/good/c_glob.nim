# `glob` finds files by a pattern. The paths are heap blocks until `globfree`.
import std/syncio

type
  Glob {.importc: "glob_t", header: "<glob.h>".} = object
    gl_pathc: csize_t
    gl_pathv: nil ptr UncheckedArray[nil cstring]

proc glob(pattern: cstring; flags: cint; onError: nil pointer; found: ptr Glob): cint {.importc, header: "<glob.h>".}
proc globfree(found: ptr Glob) {.importc, header: "<glob.h>".}
proc mkdir(path: cstring; mode: cuint): cint {.importc, header: "<sys/stat.h>".}
proc rmdir(path: cstring): cint {.importc, header: "<unistd.h>".}

proc show(pattern: string) =
  var pattern = pattern
  var found = default(Glob)
  let code = glob(pattern.toCString, 0, nil, addr found)
  echo pattern, ": ", code != 0, " ", found.gl_pathc
  let paths = found.gl_pathv
  if paths != nil:
    for i in 0 ..< int(found.gl_pathc):
      let path = paths[i]
      if path != nil: echo "  ", fromCString(path)
  globfree(addr found)

proc main =
  var names = ["c_glob_dir", "c_glob_dir/one.a", "c_glob_dir/two.a", "c_glob_dir/three.b"]
  for i in 0 ..< names.len: discard mkdir(names[i].toCString, 0o700)
  show "c_glob_dir/*.a"
  show "c_glob_dir/*"
  show "c_glob_dir/three.b"
  show "c_glob_dir/*.nothing"
  for i in countdown(names.len - 1, 0): discard rmdir(names[i].toCString)

main()
