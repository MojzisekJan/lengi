# expect: out-of-bounds 6
proc inet_pton(family: cint; s: cstring; to: pointer): cint {.importc, header: "<arpa/inet.h>".}
proc main =
  let address = alloc(4)
  if address == nil: return
  discard inet_pton(cint(when defined(macosx): 30 else: 10), cstring"::1", address)
  dealloc address
main()
