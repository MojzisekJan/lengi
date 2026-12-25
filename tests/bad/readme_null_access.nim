# expect: null-access 4
import std/syncio
var p: unchecked ptr int = nil
echo p[]
