# expect: write-to-const 7
import std/syncio

const Primes = [2, 3, 5, 7, 11]

proc set(p: ptr int; value: int) =
  p[] = value

proc main =
  for i in 0..<Primes.len:
    if Primes[i] == 7:
      set(cast[ptr int](addr Primes[i]), 8)
  echo Primes[3]

main()
