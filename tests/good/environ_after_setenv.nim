# setenv and unsetenv change the list that `environ` points to.
{.feature: "assumeSync".}
import std/syncio
proc setenv(k, v: cstring; o: cint): cint {.importc, header: "<stdlib.h>".}
proc unsetenv(k: cstring): cint {.importc, header: "<stdlib.h>".}
when defined(macosx):   # no header has it there
  var environ {.importc.}: ptr UncheckedArray[cstring]
else:
  var environ {.importc, header: "<unistd.h>".}: ptr UncheckedArray[cstring]

proc startsWith(s, start: string): bool =
  result = s.len >= start.len
  for i in 0 ..< start.len:
    if result and s[i] != start[i]: result = false

proc value(name: string): string =
  result = "none"
  var i = 0
  while cast[pointer](environ[i]) != nil:
    let entry = $environ[i]
    if entry.startsWith(name & "="): result = entry.substr(name.len + 1)
    inc i

proc main =
  echo value("LENGI_EXAMPLE")
  discard setenv(cstring"LENGI_EXAMPLE", cstring"yes", 1.cint)
  echo value("LENGI_EXAMPLE")
  discard setenv(cstring"LENGI_EXAMPLE", cstring"no", 0.cint)
  echo value("LENGI_EXAMPLE")
  discard setenv(cstring"LENGI_EXAMPLE", cstring"two", 2.cint)
  echo value("LENGI_EXAMPLE")
  discard unsetenv(cstring"LENGI_EXAMPLE")
  echo value("LENGI_EXAMPLE")
main()
