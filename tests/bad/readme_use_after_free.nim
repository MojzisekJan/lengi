# expect: use-after-free 6
import std/syncio
var s = @[1, 2, 3]
let first = addr s[0]
s.add 4
echo first[]
