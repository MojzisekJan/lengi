import std/syncio
proc memchr(p: pointer; c: cint; n: csize_t): nil pointer {.importc, header: "<string.h>".}
proc main =
  var a {.noinit.}: array[8, char]
  a[0] = 'x'
  echo memchr(addr a[0], cint(ord('x')), csize_t(8)) == cast[pointer](addr a[0])
main()
