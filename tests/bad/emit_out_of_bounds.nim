# expect: out-of-bounds 7
import std/syncio

proc fill(p: ptr UncheckedArray[uint8]; n: int) =
  {.emit: ["{ unsigned char *q_ = ", p,
    "; for (long long i_ = 0; i_ <= ", n, "; i_++)",
    " q_[i_] = 1; }"].}

proc main =
  var bytes = [0'u8, 0, 0, 0]
  fill(cast[ptr UncheckedArray[uint8]](addr bytes[0]), 4)
  echo bytes[0]

main()
