# `sched_getaffinity` sets the whole set, also behind the last processor.
import std/syncio

when defined(linux):
  proc getAffinity(pid: cint; size: csize_t; mask: ptr uint64): cint {.importc: "sched_getaffinity",
    header: "<sched.h>".}

  let mask = cast[ptr UncheckedArray[uint64]](alloc(128))
  echo getAffinity(cint(0), csize_t(128), addr mask[0])
  echo mask[0] != 0'u64, " ", mask[15]
  dealloc mask
else:
  echo "0\ntrue 0"
