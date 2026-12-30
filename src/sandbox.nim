## `--sandbox`: lengi starts itself once more with bwrap, which gives the process a view of the files where all are
## read-only. The kernel enforces this, so it does not depend on the C functions that lengi knows, and it also holds for
## the programs that the tested program starts.

import std / [os, dirs, paths, strutils]
from std / posix / posix import CCharArray

const
  Hidden = ["/tmp", "/run"]   ## get an empty folder in memory, because sockets of the desktop and of services are there

proc hostExecvp(file: pointer; argv: CCharArray): int32 {.importc: "execvp", header: "<unistd.h>".}

proc isHidden(path: string): bool =
  result = false
  for folder in Hidden:
    if path.startsWith(folder & "/"): return true

proc placeOf*(file: string): string =
  ## What must stay visible for a program: its folder, or only the file if the folder is one of the hidden ones.
  result = parentDir(file)
  for folder in Hidden:
    if result == folder: return file

proc add(list: var seq[string]; more: openArray[string]) =
  for s in more: list.add s

proc bwrapArgs(writable: string; needed: seq[string]): seq[string] =
  result = @["bwrap", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc"]
  for folder in Hidden: result.add ["--tmpfs", folder]
  for path in needed:
    if isHidden(path): result.add ["--ro-bind", path, path]
  if writable.len > 0: result.add ["--bind", writable, writable]
  result.add ["--unshare-user", "--unshare-net", "--unshare-pid", "--unshare-ipc", "--cap-drop", "ALL",
              "--new-session", "--die-with-parent", "--setenv", "TMPDIR", "/tmp"]

proc works(args: seq[string]): bool =
  ## Without this test a failure of bwrap would look like the exit code of the program.
  var command = ""
  for a in args: command.add quoteShell(a) & " "
  result = execShellCmd(command & "true") == 0

when defined(macosx):
  const Needs = "--sandbox works only on Linux"
else:
  const Needs = "--sandbox needs bwrap (the package bubblewrap) and the right to create user namespaces"

proc sandboxProblem*(writable: string): string =
  ## What prevents a sandbox, or "". Asked once before anything is compiled, `lengi test` would repeat it for every
  ## program.
  result = ""
  when defined(macosx): result = Needs
  else:
    if writable.len > 0 and not dirExists(paths.path(writable)): result = "no folder " & writable
    elif not works(bwrapArgs("", @[])): result = Needs

proc restartInSandbox*(command: seq[string]; writable: string; needed: seq[string]): string =
  ## Comes back only if it fails, with the message. `needed` are the folders that must stay visible.
  var folder = ""
  try: folder = $dirs.getCurrentDir()
  except: return "no current folder"
  if writable.len > 0 and not dirExists(paths.path(writable)): return "no folder " & writable
  var visible = needed
  visible.add [folder, parentDir(getAppFilename())]
  var args = bwrapArgs(writable, visible)
  if not works(args): return Needs
  args.add getAppFilename()
  for a in command: args.add a
  var list: seq[pointer] = @[]
  for i in 0 ..< args.len: list.add cast[pointer](args[i].toCString)
  list.add cast[pointer](0)
  discard hostExecvp(list[0], cast[CCharArray](addr list[0]))
  result = "bwrap could not be started"
