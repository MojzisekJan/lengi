# C code in a proc reads and writes the variables of the proc where they are.
import std/syncio

type Pair = object
  a, b: int32

proc scaled(x: int; factor: float): float =
  result = 0.0
  {.emit: [result, " = (double)", x, " * ", factor, ";"].}

proc product(a, b: uint64; hi: var uint64): uint64 =
  result = 0'u64
  {.emit: ["{ unsigned __int128 p_ = (unsigned __int128)", a, " * ", b, "; ", result,
    " = (unsigned long long)p_; ", hi, " = (unsigned long long)(p_ >> 64); }"].}

proc sumTo(n: int32): int32 =
  var total = 0'i32
  {.emit: ["for (int i_ = 1; i_ <= ", n, "; i_++) { if (i_ == 3) continue; ", total, " += i_; }"].}
  result = total

proc fill(p: ptr UncheckedArray[uint8]; n: int) =
  {.emit: ["{ unsigned char *q_ = ", p, "; for (long long i_ = 0; i_ < ", n, "; i_++) q_[i_] = (unsigned char)(i_ * 3); }"].}

proc swapFields(p: var Pair) =
  {.emit: ["{ int t_ = ", p.a, "; ", p.a, " = ", p.b, "; ", p.b, " = t_; }"].}

proc flags(on: bool; c: char): int =
  result = 0
  var twice = 2
  {.emit: [result, " = ", on, " ? ", c, " : -1; ", twice, " *= 2; ", twice, " += ", twice, ";"].}
  result += twice

proc main =
  echo scaled(7, 1.5)
  var hi = 0'u64
  echo product(0xFFFF_FFFF_FFFF_FFFF'u64, 3'u64, hi), " ", hi
  echo sumTo(10)
  var bytes = [0'u8, 0, 0, 0]
  fill(cast[ptr UncheckedArray[uint8]](addr bytes[0]), 4)
  echo bytes[0], " ", bytes[1], " ", bytes[3]
  var pair = Pair(a: 1, b: 2)
  swapFields pair
  echo pair.a, " ", pair.b
  echo flags(true, 'A'), " ", flags(false, 'A')
  echo 0.1, " ", 1e22, " ", 123456.789

main()
