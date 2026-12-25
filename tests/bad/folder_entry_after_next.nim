# expect: use-after-free 13
# The next readdir may overwrite the entry.
import std/syncio
proc opendir(path: cstring): nil pointer {.importc: "opendir".}
proc readdir(dir: pointer): nil pointer {.importc: "readdir".}
proc main =
  var path = "/"
  let dir = opendir(path.toCString)
  if dir == nil: return
  let first = readdir(dir)
  let second = readdir(dir)
  if first != nil and second != nil:
    echo cast[ptr UncheckedArray[uint8]](first)[21]
main()
