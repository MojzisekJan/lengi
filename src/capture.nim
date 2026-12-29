## Runs in a process of their own, for `--many-seeds`, `--all-orders` and `lengi test`. The output and what lengi found
## are kept in files without a name.

import std / [syncio, monotimes]
import platform, values, messages, signals

type
  Ending* = object
    ## The exit code alone is not enough, a program may end with 101 to 103 itself.
    code*: int
    finding*: Finding
    signal*: int           ## that ended the process, 0 if it ended itself. `exit(-1)` gives 255 as the code

  Capture* = object
    output, err, verdict: int32
    pid*: int32            ## 0 in the new process

proc cFork*(): int32 {.importc: "fork", header: "<unistd.h>".}
proc cWait*(pid: int32; status: var int32; options: int32): int32 {.importc: "waitpid", header: "<sys/wait.h>".}
proc cDup2(a, b: int32): int32 {.importc: "dup2", header: "<unistd.h>".}
proc cClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc cExit(code: int32) {.importc: "_exit", header: "<unistd.h>".}
proc cSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc cPread(fd: int32; p: pointer; n, offset: int): int {.importc: "pread", header: "<unistd.h>".}
proc cRead(fd: int32; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc cWrite(fd: int32; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc cKill(pid, sig: int32): int32 {.importc: "kill", header: "<signal.h>".}
proc cUsleep(microseconds: uint32): int32 {.importc: "usleep", header: "<unistd.h>".}

proc endingWith*(finding: Finding): Ending =
  Ending(finding: finding, code: case finding
                                 of NothingFound: 0
                                 of ErrorFound: 101
                                 of LeaksFound: 102
                                 of UnsupportedFound: 103)

proc copyAll*(source, dest: int32): bool =
  var part = newString(65536)
  while true:
    let n = cRead(source, cast[pointer](part.toCString), part.len)
    if n <= 0: return n == 0
    var done = 0
    while done < n:
      let written = cWrite(dest, cast[pointer](cast[int](part.toCString) + done), n - done)
      if written <= 0: return false
      done += written

proc exitCode*(status: int32): int =
  ## Of the result of `waitpid`, as a shell shows it.
  let signal = int(status and 0x7f'i32)
  if signal != 0: 128 + signal else: int((status shr 8'i32) and 0xff'i32)

proc startCapture*(c: var Capture): string =
  ## Comes back twice, as `fork` does. Returns "" or the error message.
  c = Capture(output: hostMemoryFile(), err: hostMemoryFile(), verdict: hostMemoryFile(), pid: -1'i32)
  if c.output < 0'i32 or c.err < 0'i32 or c.verdict < 0'i32: return "cannot keep the output of a run"
  passStops()
  c.pid = cFork()
  if c.pid == 0'i32: forgetStops()
  else: passTo c.pid
  if c.pid < 0'i32: return "cannot start a process for a run"
  result = ""
  if c.pid == 0'i32:
    discard cDup2(c.output, 1'i32)
    discard cDup2(c.err, 2'i32)
    for file in [c.output, c.err]:
      if file > 2'i32: discard cClose(file)
    keepResult c.verdict

proc writeVerdict*(ending: Ending) =
  ## Nothing is written if nothing was found.
  if ending.finding != NothingFound and not writeResult(uint8(ord(ending.finding))):
    writeMessage "lengi: the kind of the error could not be kept, only the exit code " & $ending.code & "\n"

proc leaveCapture*(ending: Ending) =
  ## The end of the new process.
  writeVerdict ending
  flushFile stdout
  cExit int32(ending.code)

proc endCapture*(c: Capture; ending: var Ending): string =
  ## Waits for the process. It leaves no verdict if nothing was found, if it was killed or if it became another
  ## program. Then only the exit code counts. Returns "" or the error message.
  var status = 0'i32
  var finding = 0'u8     # stays if the file is empty
  let waited = cWait(c.pid, status, 0'i32)
  passTo 0'i32
  if waited < 0'i32: return "cannot wait for the process of a run"
  if cPread(c.verdict, addr finding, 1, 0) < 0 or int(finding) > ord(high(Finding)):
    return "cannot read the result of a run"
  ending = Ending(code: exitCode(status), finding: Finding(finding), signal: int(status and 0x7f'i32))
  result = ""

proc endCaptureWithin*(c: Capture; ending: var Ending; nanoseconds: int64; late: var bool): string =
  ## As `endCapture`, for a run that may wait for ever. After the given time the run gets SIGTERM, so it says where it
  ## waits, and SIGKILL two seconds later.
  const NoHang = 1'i32
  let start = ticks(getMonoTime())
  var status = 0'i32
  var pause = 50'u32      # microseconds
  late = false
  var killed = false
  while true:
    let waited = cWait(c.pid, status, NoHang)
    if waited < 0'i32:
      passTo 0'i32
      return "cannot wait for the process of a run"
    if waited > 0'i32: break
    let passed = ticks(getMonoTime()) - start
    if passed >= nanoseconds and not late:
      late = true
      discard cKill(c.pid, 15'i32)
    elif passed >= nanoseconds + 2_000_000_000'i64 and not killed:
      killed = true
      discard cKill(c.pid, 9'i32)
    discard cUsleep(pause)
    if pause < 2000'u32: pause = pause * 2'u32
  passTo 0'i32
  var finding = 0'u8
  if cPread(c.verdict, addr finding, 1, 0) < 0 or int(finding) > ord(high(Finding)):
    return "cannot read the result of a run"
  ending = Ending(code: exitCode(status), finding: Finding(finding), signal: int(status and 0x7f'i32))
  result = ""

proc close*(c: Capture) =
  for file in [c.output, c.err, c.verdict]:
    if file >= 0'i32: discard cClose(file)

proc contents(fd: int32; start = 0): string =
  result = ""
  var part = newString(65536)
  while true:
    let n = cPread(fd, cast[pointer](part.toCString), part.len, start + result.len)
    if n <= 0: return
    result.add part.substr(0, n - 1)

proc outputOf*(c: Capture): string = contents(c.output)
proc errorsOf*(c: Capture): string = contents(c.err)

proc costsOf*(c: Capture): string = contents(c.verdict, 1)
  ## What the run has left with `writeCosts`.

proc show*(c: Capture): bool =
  ## False when not all of the output could be written.
  result = true
  for (saved, dest) in [(c.output, 1'i32), (c.err, 2'i32)]:
    if cSeek(saved, 0, 0'i32) != 0 or not copyAll(saved, dest): result = false
