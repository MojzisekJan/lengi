import std/[tables, hashes, sets]
var t = initTable[int, string]()
for i in 0 .. 20: t[i * 1000003] = $i
echo t[5 * 1000003], " ", hash(12345), " ", hash("text"), " ", hash(0xFFFF_FFFF_FFFF'i64), " ", toHashSet([1, 2, 3]).len
