## The struct has a field with another size in C.
import std/syncio
type Limit {.importc: "struct rlimit", header: "<sys/resource.h>".} = object
  rlim_cur: float32
var limit = default(Limit)
echo sizeof(limit)
