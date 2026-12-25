# expect: write-to-const 4
import std/syncio
var s = cstring"text"
s[0] = 'T'
echo s
