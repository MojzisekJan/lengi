# expect: invalid-value 9
# A C program may treat this bool as true and as false at the same time.
import std/syncio
type Options = object
  size: int32
  verbose: bool
var o = Options(size: 1'i32, verbose: false)
cast[ptr uint8](addr o.verbose)[] = 2'u8
if o.verbose: echo "yes"
