# expect: div-by-zero 4
# compile: -d:danger
import std/syncio
proc share(total, people: int): int {.noinline.} = total div people
echo share(10, 0)
