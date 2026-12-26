# expect: out-of-bounds 10
import std/syncio
proc strlen(s: cstring): csize_t {.importc, header: "<string.h>".}
proc main =
  var s = "a text that is too long to be kept "
  s.add "inside of the string"
  let p = toCString(s)
  echo strlen(p)
  s.setLen 10       # writes no zero, `p` still ends where it did
  echo strlen(p)
main()
