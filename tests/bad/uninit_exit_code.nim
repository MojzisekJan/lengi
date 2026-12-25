# expect: uninit-use 2
proc main =
  var buf {.noinit.}: array[2, int]
  buf[0] = 3
  programResult = buf[1]
main()
