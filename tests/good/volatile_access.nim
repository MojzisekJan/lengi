# Volatile reads and writes of several types, also of an element and a field.
import std / [syncio, volatile]

type Port = object
  mode: uint8
  data: array[3, int16]

proc main() =
  var n = 5
  volatileStore(addr n, volatileLoad(addr n) + 2)
  var port = Port(mode: 200'u8, data: [1'i16, -2'i16, 3'i16])
  volatileStore(addr port.data[2], volatileLoad(addr port.data[1]))
  volatileStore(addr port.mode, volatileLoad(addr port.mode) + 100'u8)
  echo n, " ", port.data[2], " ", port.mode
main()
