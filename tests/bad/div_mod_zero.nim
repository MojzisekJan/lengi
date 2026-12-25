# expect: div-by-zero 9
# compile: -d:danger
import std/syncio

proc main =
  var buckets = 4'u32
  var hits = 0
  for hash in 100'u32..104'u32:
    if hash mod buckets == 0'u32:
      inc hits
    buckets = buckets - 1'u32
  echo hits

main()
