# expect: use-after-free 10
proc opendir(path: cstring): nil pointer {.importc: "opendir".}
proc readdir(dir: pointer): nil pointer {.importc: "readdir".}
proc closedir(dir: pointer): cint {.importc: "closedir".}
proc main =
  var path = "/"
  let dir = opendir(path.toCString)
  if dir == nil: return
  discard closedir(dir)
  discard readdir(dir)
main()
