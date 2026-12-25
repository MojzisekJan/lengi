# expect: div-by-zero 6
# compile: -d:danger
import std/syncio

proc average(sum, count: int): int {.noinline.} =
  result = sum div count

proc main =
  echo average(10, 5)
  echo average(10, 0)

main()
