# expect: out-of-bounds 11
# lengi: --array-bounds
import std/syncio
type T = object
  name: array[8, char]
  admin: int64

proc main =
  var t = default(T)
  var text = "a long name."
  copyMem(addr t.name[0], readRawData(text), 12)
  echo t.admin
main()
