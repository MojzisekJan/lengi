# expect: bad-shift 3
import std/syncio
proc mask(bits: int): uint64 = (1'u64 shl bits) - 1'u64
echo mask(64)
