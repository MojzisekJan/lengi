# expect: broken-law 6
# lengi: --laws
# compares numbers as numbers, but any other part as text. Never called by a sort.
import std / [syncio, strutils]

proc compareVersions(a, b: string): int {.noinline.} =
  let x = a.split('.')
  let y = b.split('.')
  for i in 0 ..< min(x.len, y.len):
    var n, m = 0
    var numbers = true
    try:
      n = parseInt(x[i])
      m = parseInt(y[i])
    except: numbers = false
    if numbers:
      if n != m: return cmp(n, m)
    elif x[i] != y[i]: return cmp(x[i], y[i])
  result = cmp(x.len, y.len)

proc main() =
  echo compareVersions("1.9", "1.10"), compareVersions("1.10", "1.1a"), compareVersions("1.1a", "1.9")
main()
