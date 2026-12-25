# expect: overlap 4
import std/syncio
var line = [1, 2, 3, 4, 5]
copyMem addr line[1], addr line[0], 4 * sizeof(int)
echo line[4]
