# Hashing of strings and integers, growth and deletion.
import std/[syncio, tables]

proc main =
  var words = initTable[string, int]()
  for w in ["one", "two", "three", "two", "a word with more than fourteen characters", "one", "two"]:
    if words.hasKey(w): words[w] = words.getOrDefault(w) + 1
    else: words[w] = 1
  echo words.len, " ", words.getOrDefault("two"), " ", words.getOrDefault("none")
  var squares = initTable[int, seq[int]]()
  for i in 0..200:
    squares[i * 7] = @[i, i * i]
  var sum = 0
  for k, v in squares.pairs:
    sum = sum + k + v[1]
  echo squares.len, " ", sum

main()
