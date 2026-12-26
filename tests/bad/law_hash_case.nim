# expect: broken-law 10
# lengi: --laws
# `==` ignores the case, `hash` does not. In Leng both types are a string.
import std / [syncio, tables, hashes, strutils]
type
  Header = distinct string
  File = distinct string
func `==`(a, b: Header): bool {.noinline.} =
  cmpIgnoreCase(string(a), string(b)) == 0
func hash(h: Header): Hash {.noinline.} =
  hash(string(h))
func `==`(a, b: File): bool {.noinline.} = string(a) == string(b)
func hash(f: File): Hash {.noinline.} = hash(string(f))
proc main() =
  var files = initTable[File, int]()
  var headers = initTable[Header, int]()
  for name in ["Host", "Accept", "Date", "Server", "Via", "Content-Type"]:
    files[File(name)] = name.len
    files[File(name.toLowerAscii)] = name.len
    headers[Header(name)] = name.len
  echo files.len, headers.getOrDefault(Header("content-type"), 0)
main()
