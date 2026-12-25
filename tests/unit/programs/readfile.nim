# Reads the file that is named as its argument, twice. A file that ends with `=` is an error in this program.
import std / [syncio, cmdline]

proc main() {.raises.} =
  let name = paramStr(1)
  let first = readFile(name)
  if first != readFile(name): quit "two different files"
  let next = cast[ptr UncheckedArray[char]](alloc(first.len))
  for i in 1 ..< first.len: next[i - 1] = first[i]
  for i in 0 ..< first.len:
    if first[i] == '=' and next[i] == ' ': echo "blank"
  dealloc next

try: main()
except: quit "cannot read"
