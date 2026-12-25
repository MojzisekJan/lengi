# expect: invalid-free 4
import std/syncio
var x = 1
dealloc addr x
echo x
