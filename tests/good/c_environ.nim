import std/syncio

when defined(macosx):   # no header has it there
  var environ {.importc: "environ".}: unchecked ptr UncheckedArray[unchecked cstring]
else:
  var environ {.importc: "environ", header: "<unistd.h>".}: unchecked ptr UncheckedArray[unchecked cstring]

proc count(): int =
  result = 0
  {.cast(assumeSync).}:
    while environ[result] != nil: inc result

echo count() > 0
