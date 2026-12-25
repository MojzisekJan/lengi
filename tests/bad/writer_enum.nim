# expect: invalid-value 19
import std/syncio

type
  State = enum idle, running, stopped
  Job = object
    id: int32
    state: State

proc load(dest: ptr Job; bytes: openArray[uint8]) =
  copyMem dest, unsafeAddr bytes[0], bytes.len

proc main =
  let job = cast[ptr Job](alloc0(sizeof(Job)))
  job.state = running
  let packet = [1'u8, 0, 0, 0, 9, 0, 0, 0]
  load job, packet
  echo "loaded"
  case job.state
  of idle: echo "idle"
  of running: echo "running"
  of stopped: echo "stopped"
  dealloc job

main()
