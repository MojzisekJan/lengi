# String functions whose arguments lie close together, and parsing in a loop.
import std/syncio

{.pragma: str, header: "<string.h>".}
{.pragma: lib, header: "<stdlib.h>".}
type Text = nil cstring
proc strncpy(to, src: cstring; n: csize_t): cstring {.importc, str, discardable.}
proc strstr(s, part: cstring): Text {.importc, str.}
proc strerror(code: cint): cstring {.importc, str.}
proc strtol(s: cstring; stop: ptr cstring; base: cint): clong {.importc, lib.}
proc posix_memalign(p: ptr nil pointer; align, size: csize_t): cint {.importc, lib.}

proc copies =
  var room = default(array[32, char])
  room[0] = 'a'
  room[1] = 'b'
  let s = cast[cstring](addr room)
  strncpy(cast[cstring](addr room[3]), s, 20)   # reads three bytes and fills the rest
  echo $s, " ", $cast[cstring](addr room[3])

proc numbers =
  const Count = 40000
  var text = newString(2 * Count)
  for i in 0 ..< Count:
    text[2 * i] = char(ord('0') + i mod 10)
    text[2 * i + 1] = ' '
  var at = text.toCString
  var sum = 0
  for i in 0 ..< Count: sum += int(strtol(at, addr at, 10))
  echo sum

proc searches =
  let s = cstring"aab aab"
  echo $cast[cstring](strstr(s, cstring"ab")), "|", strstr(s, cstring"abc") == nil, "|",
    strstr(cstring"", cstring"a") == nil, "|", strstr(cstring"", cstring"") != nil

proc errors =
  let missing = strerror(2)
  let denied = strerror(13)
  echo $missing, ", ", $denied

proc alignments =
  var p: nil pointer = nil
  echo posix_memalign(addr p, csize_t(1) shl 62, 8) != 0, " ", p == nil

copies()
numbers()
searches()
errors()
alignments()
