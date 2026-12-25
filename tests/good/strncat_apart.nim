# system: linux
# strncat with a source right in front of the target. The checked variant of macOS takes this for an overlap and aborts.
import std/syncio

proc strncat(to, src: cstring; n: csize_t): cstring {.importc, header: "<string.h>", discardable.}

proc main =
  var room = default(array[32, char])
  room[8] = 'x'
  room[9] = 'y'
  strncat(cast[cstring](addr room[10]), cast[cstring](addr room[8]), 2)   # does not read the zero
  echo $cast[cstring](addr room[10])

main()
