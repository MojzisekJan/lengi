# A long string that shares its block gets a shorter length. The library copies all the old characters into the new
# block, more than the new length.
import std/syncio

proc long30(): string =
  result = ""
  for i in 0 ..< 30: result.add char(ord('a') + i mod 26)

proc main =
  let seed = long30()
  var c = seed
  let p = beginStore(c, 3)
  p[0] = 'x'
  p[1] = 'y'
  p[2] = 'z'
  endStore(c)
  echo c, " ", c.len, " ", seed

main()
