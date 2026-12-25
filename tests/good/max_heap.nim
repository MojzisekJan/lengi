# lengi: --max-heap:1
# With lengi most of these blocks are refused. A table and a seq have to stay correct, whatever they still hold.
import std / [syncio, tables]

proc main() =
  var t = initTable[int, int]()
  for i in 0 ..< 60_000: t[i] = i * 2
  var walked, wrong = 0
  for k, v in t.pairs:
    inc walked
    if v != k * 2 or t.getOrDefault(k, -1) != v: inc wrong
  echo "all found: ", walked == t.len, ", wrong: ", wrong
  t[0] = 99
  echo "changed: ", t.getOrDefault(0, -1)
  # what is freed can be used again
  var total = 0
  for i in 0 ..< 100:
    let p = cast[ptr UncheckedArray[int]](alloc0(1000 * i + 8))
    total += p[0] + 1
    dealloc p
  echo total

main()
