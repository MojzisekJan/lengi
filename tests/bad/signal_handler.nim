# expect: use-after-free 9
# The handler uses a block that the program has freed.
proc raiseSignal(sig: cint): cint {.importc: "raise", header: "<signal.h>".}
proc signal(sig: cint; handler: proc (sig: cint) {.cdecl.}): nil pointer {.importc: "signal", header: "<signal.h>".}

var counter = cast[ptr int](alloc0(sizeof(int)))

proc onSignal(sig: cint) {.cdecl.} =
  {.cast(assumeSync).}: counter[] += int(sig)

discard signal(cint(10), onSignal)
discard raiseSignal(cint(10))
dealloc counter
discard raiseSignal(cint(10))
