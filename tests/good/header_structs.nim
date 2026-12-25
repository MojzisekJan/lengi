# Structs and constants of the C library. The C compiler gives their layout and values.
import std/syncio

{.feature: "assumeSync".}

type
  Timespec {.importc: "struct timespec", header: "<time.h>".} = object
    tv_sec, tv_nsec: int
  Address {.importc: "struct in_addr", header: "<netinet/in.h>".} = object
    s_addr: uint32
  InetAddress {.importc: "struct sockaddr_in", header: "<netinet/in.h>".} = object
    sin_family, sin_port: uint16
    sin_addr: Address
  Storage {.importc: "struct sockaddr_storage", header: "<sys/socket.h>".} = object
    ss_family: uint16
  Part {.importc: "struct iovec", header: "<sys/uio.h>".} = object
    iov_base: unchecked pointer
    iov_len: uint

var
  AF_INET {.importc, header: "<sys/socket.h>".}: cint

proc clockGettime(id: cint; t: ptr Timespec): cint {.importc: "clock_gettime", header: "<time.h>".}
proc socket(family, kind, protocol: cint): cint {.importc, header: "<sys/socket.h>".}
proc bindTo(fd: cint; address: pointer; size: uint32): cint {.importc: "bind", header: "<sys/socket.h>".}
proc writev(fd: cint; parts: ptr Part; count: cint): int {.importc, header: "<sys/uio.h>".}
proc inetPton(family: cint; text: cstring; dest: ptr Address): cint {.importc: "inet_pton", header: "<arpa/inet.h>".}
proc getsockname(fd: cint; address: pointer; size: ptr uint32): cint {.importc, header: "<sys/socket.h>".}

proc main() =
  var t = default(Timespec)
  echo clockGettime(1'i32, addr t) == 0'i32, " ", t.tv_sec > 0 or t.tv_nsec > 0, " ", sizeof(t)

  let fd = socket(AF_INET, 1'i32, 0'i32)
  var mine = default(InetAddress)
  mine.sin_family = uint16(AF_INET)
  mine.sin_addr.s_addr = 0x0100007f'u32
  echo bindTo(fd, addr mine, uint32(sizeof(mine))), " ", sizeof(mine)
  var got = default(Storage)
  var size = uint32(sizeof(got))
  echo size
  echo getsockname(fd, addr got, addr size), " ", got.ss_family == uint16(AF_INET), " ", size
  echo cast[ptr InetAddress](addr got).sin_addr.s_addr

  var parts = default(array[2, Part])
  parts[1].iov_len = 7'u
  echo sizeof(parts), " ", parts[1].iov_len, " ", parts[1].iov_base == nil
  var text = "abc\n"
  parts[0] = Part(iov_base: cast[unchecked pointer](toCString(text)), iov_len: 2'u)
  parts[1] = Part(iov_base: cast[unchecked pointer](cast[uint](toCString(text)) + 2'u), iov_len: 2'u)
  flushFile stdout
  echo writev(1'i32, addr parts[0], 2'i32)
  var address = default(Address)
  echo inetPton(AF_INET, "127.0.0.1", addr address), " ", address.s_addr

main()
