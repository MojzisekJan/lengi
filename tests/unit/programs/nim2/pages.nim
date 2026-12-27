## The memory manager of --mm:refc goes from one mapping of the system to the one beside it.
type Big = array[70_000, int]
var kept: seq[ref Big] = @[]
for i in 0 ..< 40:
  let b = new(Big)
  b[69_999] = i
  kept.add b
  if i mod 3 == 0: kept.delete 0
var sum = 0
for b in kept: sum += b[69_999]
try: discard kept[100]
except IndexDefect: echo "caught"
echo kept.len, " ", sum
