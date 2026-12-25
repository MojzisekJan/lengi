# Globals with an initial value, changed from the main module.
import std/syncio

const Names = ["zero", "one", "two and a longer name than fits into the short form"]

var total = 10
var log: seq[string] = @["start"]
let limit = total + Names.len

for i in 0..<Names.len:
  log.add Names[i]
  total = total + Names[i].len
echo total, " ", limit
for x in log: echo x
