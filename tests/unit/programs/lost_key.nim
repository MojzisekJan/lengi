import std / [syncio, tables, hashes, strutils]

type Header = object
  name: string

func `==`(a, b: Header): bool = cmpIgnoreCase(a.name, b.name) == 0
func hash(h: Header): Hash = hash(h.name)

proc main() =
  var lengths = initTable[Header, int]()
  lengths[Header(name: "Content-Length")] = 120
  echo lengths.getOrDefault(Header(name: "content-length"), 0)
  for name in ["Host", "Accept", "Date", "Server"]: lengths[Header(name: name)] = name.len
  echo lengths.getOrDefault(Header(name: "content-length"), 0)

main()
