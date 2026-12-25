# Addresses, names and messages in several parts.
import std/syncio

{.pragma: net, header: "<arpa/inet.h>".}
type
  Text = nil cstring
  Info = object
    flags, family, kind, protocol: cint
    size: uint32
    first, second: nil pointer   # the address and the name, in the order of the system
    next: nil ptr Info
  List = nil ptr Info
  Part = object
    place: pointer
    size: csize_t
  Message = object
    address: nil pointer
    addressSize: cuint
    parts: ptr Part
    count: csize_t
    extra: nil pointer
    extraSize: csize_t
    flags: cint
proc htons(x: uint16): uint16 {.importc, net.}
proc ntohs(x: uint16): uint16 {.importc, net.}
proc htonl(x: uint32): uint32 {.importc, net.}
proc ntohl(x: uint32): uint32 {.importc, net.}
proc inet_pton(family: cint; s: cstring; to: pointer): cint {.importc, net.}
proc inet_ntop(family: cint; address: pointer; to: cstring; n: cuint): Text {.importc, net.}
proc inet_addr(s: cstring): uint32 {.importc, net.}
proc getaddrinfo(name, service: nil cstring; hints: List; found: ptr List): cint {.importc: "getaddrinfo".}
proc freeaddrinfo(found: List) {.importc: "freeaddrinfo".}
proc gai_strerror(code: cint): cstring {.importc: "gai_strerror".}
proc if_nametoindex(name: cstring): cuint {.importc: "if_nametoindex".}
proc if_indextoname(index: cuint; name: cstring): Text {.importc: "if_indextoname".}
proc socketpair(domain, kind, protocol: cint; fds: ptr cint): cint {.importc: "socketpair".}
proc sendmsg(fd: cint; m: ptr Message; flags: cint): int {.importc: "sendmsg".}
proc readv(fd: cint; parts: ptr Part; n: cint): int {.importc: "readv".}
proc writev(fd: cint; parts: ptr Part; n: cint): int {.importc: "writev".}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}

const
  Inet = cint(2)
  Inet6 = cint(when defined(macosx): 30 else: 10)
  Numeric = cint(4)   # AI_NUMERICHOST

proc addresses =
  echo htons(0x1234'u16), " ", ntohs(0x1234'u16), " ", htonl(0x12345678'u32), " ", ntohl(1'u32)
  var bytes = default(array[16, uint8])
  var room = default(array[64, char])
  let text = cast[cstring](addr room)
  echo inet_pton(Inet, cstring"192.168.1.20", addr bytes), " ", bytes[0], " ", bytes[3], " ",
    inet_ntop(Inet, addr bytes, text, 64) != nil, " ", $text
  echo inet_pton(Inet6, cstring"fe80::1:2", addr bytes), " ", bytes[0], " ", bytes[15], " ",
    inet_ntop(Inet6, addr bytes, text, 64) != nil, " ", $text
  echo inet_pton(Inet, cstring"1.2.3", addr bytes), " ", inet_pton(99, cstring"1.2.3.4", addr bytes), " ",
    inet_ntop(Inet, addr bytes, text, 3) == nil, " ", inet_ntop(99, addr bytes, text, 64) == nil
  echo inet_addr(cstring"127.0.0.1"), " ", inet_addr(cstring"x")

proc names =
  var hints = default(Info)
  hints.flags = Numeric
  hints.kind = 1
  var list: List = nil
  echo getaddrinfo(cstring"10.1.2.3", cstring"8080", addr hints, addr list)
  let info = list
  if info != nil:
    let address = cast[ptr UncheckedArray[uint8]](when defined(macosx): info.second else: info.first)
    echo info.family, " ", info.kind, " ", info.size, " ", address[2], " ", address[3], " ", address[4], " ",
      address[7], " ", info.next == nil
  freeaddrinfo(list)
  let code = getaddrinfo(cstring"no address", nil, addr hints, addr list)
  echo code != 0, " ", $gai_strerror(code)
  var room = default(array[16, char])
  echo if_nametoindex(cstring"no such one"), " ", if_indextoname(0, cast[cstring](addr room)) == nil

proc parts =
  var fds = [cint(-1), cint(-1)]
  echo socketpair(1, 1, 0, addr fds[0])
  var hello = ['h', 'e', 'l', 'l', 'o']
  var numbers = [1'u16, 2, 3]
  var output = [Part(place: addr hello, size: 5), Part(place: addr hello, size: 0), Part(place: addr numbers, size: 6)]
  echo writev(fds[0], addr output[0], 3)
  var first = default(array[7, char])
  var second = default(array[8, uint8])
  var input = [Part(place: addr first, size: 7), Part(place: addr second, size: 8)]
  echo readv(fds[1], addr input[0], 2), " ", first[4], " ", ord(first[5]), " ",
    second[0], second[1], second[2], second[4]
  var message = Message(address: nil, addressSize: 0, parts: addr output[0], count: 3, extra: nil, extraSize: 0,
                        flags: 0)
  echo sendmsg(fds[1], addr message, 0), " ", readv(fds[0], addr input[0], 1), " ", readv(fds[0], addr input[0], 1)
  echo writev(fds[0], addr output[0], -1), " ", close(fds[0]), close(fds[1])

addresses()
names()
parts()
