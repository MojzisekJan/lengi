# expect: out-of-bounds 7
proc strcat(to, src: cstring): cstring {.importc, header: "<string.h>".}
proc main =
  var text = default(array[8, char])
  let s = cast[cstring](addr text)
  discard strcat(s, cstring"four")
  discard strcat(s, cstring"more")
main()
