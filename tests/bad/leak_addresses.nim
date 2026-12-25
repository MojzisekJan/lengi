# expect: leak 5
proc getaddrinfo(name, service: nil cstring; hints: nil pointer; found: ptr nil pointer): cint {.importc.}
proc main =
  var list: nil pointer = nil
  discard getaddrinfo(cstring"127.0.0.1", nil, nil, addr list)
main()
