# expect: out-of-bounds 9
# The count for poll is far larger than the list.
type PollFd = object
  fd: cint
  events, revents: int16
proc poll(fds: ptr PollFd; n: culong; timeout: cint): cint {.importc, header: "<poll.h>".}
proc main() =
  var one = PollFd(fd: 0, events: 0, revents: 0)
  discard poll(addr one, culong(0x8000_0000_0000_0001'u64), 0)
main()
