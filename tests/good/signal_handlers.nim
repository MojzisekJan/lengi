# Handlers run between two instructions, nested ones too, and a wait ends with EINTR or goes on.
import std / [syncio, assertions]
import std / posix / posix

type
  Microseconds = (when defined(macosx): cint else: clong)
  Handler = proc (sig: cint) {.cdecl.}
  Sigaction {.importc: "struct sigaction", header: "<signal.h>".} = object
    sa_handler: nil Handler
    sa_flags: cint
  Timeval {.importc: "struct timeval", header: "<sys/time.h>".} = object
    tv_sec: Time
    tv_usec: Microseconds
  Itimerval {.importc: "struct itimerval", header: "<sys/time.h>".} = object
    it_interval: Timeval
    it_value: Timeval

proc sigaction(sig: cint; act, old: nil ptr Sigaction): cint {.importc, header: "<signal.h>".}
proc setitimer(which: cint; wanted, old: nil ptr Itimerval): cint {.importc, header: "<sys/time.h>".}
proc raiseSignal(sig: cint): cint {.importc: "raise", header: "<signal.h>".}

const
  Usr1 = when defined(macosx): cint(30) else: cint(10)
  Usr2 = when defined(macosx): cint(31) else: cint(12)
  Alarm = cint(14)
  Restart = when defined(macosx): cint(2) else: cint(0x1000_0000)

var log = ""
var nested = false

proc onSignal(sig: cint) {.cdecl.} =
  {.cast(assumeSync).}:
    log.add "<" & $sig
    if sig == Usr1 and not nested:
      nested = true
      discard raiseSignal(Usr1)   # has to wait until this handler returns
      discard raiseSignal(Usr2)
      log.add " back"
    log.add ">"

proc install(sig, flags: cint) =
  var action = default(Sigaction)
  action.sa_handler = onSignal
  action.sa_flags = flags
  assert sigaction(sig, addr action, nil) == 0

proc alarmIn(ms: int) =
  var timer = Itimerval(it_value: Timeval(tv_sec: Time(0), tv_usec: Microseconds(ms * 1000)))
  discard setitimer(cint(0), addr timer, nil)

proc sleepLong(): bool =
  ## False when a signal ended it.
  var wanted = Timespec(tv_sec: Time(5), tv_nsec: clong(0))
  var left = default(Timespec)
  result = nanosleep(wanted, left) == 0
  assert result or int(left.tv_sec) > 0

proc waitForChild(): int =
  ## Reads a byte that the child sends after the alarm.
  var fds = [cint(0), cint(0)]
  assert pipe(addr fds[0]) == 0
  let pid = fork()
  var byte = 'x'
  if pid == Pid(0):
    var pause = Timespec(tv_sec: Time(0), tv_nsec: clong(300_000_000))
    var left = default(Timespec)
    discard nanosleep(pause, left)
    discard write(fds[1], addr byte, 1)
    exitnow(0)
  alarmIn 50
  result = read(fds[0], addr byte, 1)
  var status = cint(0)
  while waitpid(pid, status, 0) < Pid(0): discard

install Usr1, 0
install Usr2, 0
discard raiseSignal(Usr1)
echo log
log = ""
install Alarm, 0
alarmIn 50
echo "slept: ", sleepLong(), " ", log
echo "read: ", waitForChild(), " ", log
install Alarm, Restart
echo "read: ", waitForChild(), " ", log
