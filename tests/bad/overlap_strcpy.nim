# expect: overlap 9
proc strcpy(to, src: cstring): cstring {.importc, header: "<string.h>".}
proc main =
  var text = default(array[16, char])
  text[0] = 'a'
  text[1] = 'b'
  text[2] = 'c'
  let s = cast[cstring](addr text)
  discard strcpy(cast[cstring](addr text[1]), s)
main()
