# The sort of the library with its temporary buffer, by a comparison proc.
import std/[syncio, algorithm]

proc main =
  var x = 12345
  var numbers: seq[int] = @[]
  for i in 0..299:
    x = (x * 1103515245 + 12345) and 0x7fffffff
    numbers.add x mod 1000
  sort(numbers, proc (a, b: int): int = cmp(a, b))
  var ordered = true
  for i in 1..<numbers.len:
    if numbers[i - 1] > numbers[i]: ordered = false
  echo ordered, " ", numbers[0], " ", numbers[299]
  var words = @["pear", "apple", "a very long name of a fruit", "fig", "apple"]
  sort(words, proc (a, b: string): int = cmp(a, b))
  for w in words: echo w

main()
