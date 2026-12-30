## For `--hooks`: makes the compiler keep the hooks of a program. It puts small procs into their callers and removes the
## ones that nobody calls, and then nothing is left of a hook that could be tested.
##
## No option of the compiler prevents this. But it works in steps, keeps the result of each step in files, and goes on
## from a file that is newer than what was made of it. So this module changes two of the files:
##
## 1. `*.s.nif`, the checked source of a module: every hook gets the pragma `noinline`. An index at the end of the file
##    has the places of the declarations, also of the type variables of a generic proc and of what is declared in a proc
##    and has a name of its own in the module. None of them may move, so white space between the two that are next to
##    the pragma gives the room.
## 2. `*.x.nif`, the lowered module: the hooks become roots, the procs that are kept without a caller. The list of the
##    roots is at the start, so the place of the index and that of the first declaration change by its growth.

import std / [syncio, strutils, dirs, paths, files, algorithm]
import hostfiles

const
  Pragma = "(noinline)"
  Hooks = ["=destroy", "=wasMoved", "=dup", "=copy", "=sink"]
  Space = {' ', '\n'}

proc skipSpace*(s: string; at: int): int =
  result = at
  while result < s.len and s[result] in Space: inc result

proc skipText*(s: string; at: int): int =
  ## Behind a string or a character. Quotes in it are escaped with a number.
  result = at + 1
  while result < s.len and s[result] != s[at]: inc result
  inc result

proc skipAtom*(s: string; at: int): int =
  result = if s[at] in {'"', '\''}: skipText(s, at) else: at
  while result < s.len and s[result] notin Space + {'(', ')', '"', '\''}: inc result

proc skipNode*(s: string; at: int): int =
  ## Behind the next node.
  result = skipSpace(s, at)
  if result >= s.len: return
  if s[result] != '(': return skipAtom(s, result)
  var depth = 0
  while result < s.len:
    case s[result]
    of '"', '\'': result = skipText(s, result) - 1
    of '(': inc depth
    of ')': dec depth
    else: discard
    inc result
    if depth == 0: return

proc isHook(s: string; at: int; behind: set[char]): bool =
  ## At the name in `(proc@,5 :=destroy.0.`. The names of generated hooks go on with `_`.
  for h in Hooks:
    if s.len > at + h.len and s[at + h.len] in behind and s.substr(at, at + h.len - 1) == h: return true
  result = false

proc withoutSpace(s: string; need: int; left: var int): string =
  ## Leaves out up to `need` characters of white space that separate nothing.
  result = ""
  left = need
  var i = 0
  while i < s.len:
    if s[i] in {'"', '\''}:
      let stop = skipText(s, i)
      result.add s.substr(i, stop - 1)
      i = stop
    elif s[i] in Space:
      let stop = skipSpace(s, i)
      let needed = if stop < s.len and s[stop] == '(': 0 else: 1
      let gone = min(left, stop - i - needed)
      left -= gone
      result.add s.substr(i + gone, stop - 1)
      i = stop
    else:
      result.add s[i]
      inc i

proc isIndexed(s: string; at: int): bool =
  ## At a `(`. The names of other declarations, such as `x.0`, have one dot.
  let name = skipSpace(s, skipAtom(s, at + 1))
  if name >= s.len or s[name] != ':': return false
  var dots = 0
  for i in name ..< skipAtom(s, name): dots += ord(s[i] == '.')
  result = dots > 1

proc movable(s: string; at, first, last: int; before, behind: var int) =
  ## The part around `at` that has no declaration of the index. All of them must keep their places.
  before = skipAtom(s, first + 1)
  behind = last
  var i = before
  while i < last:
    if s[i] in {'"', '\''}: i = skipText(s, i)
    else:
      if s[i] == '(' and isIndexed(s, i):
        if i >= at:
          behind = i
          while s[behind-1] in Space: dec behind     # the index has the place in front of the white space
          return
        before = skipAtom(s, i + 1)
      inc i

proc keepHook*(s: string; start, name: int): string =
  ## The proc at `start` with the pragma and the same length, or "" if it has one or there is no room.
  let stop = skipNode(s, start)
  var at = skipAtom(s, name)
  for _ in 1 .. 5: at = skipNode(s, at)      # export marker, pattern, type variables, parameters, result
  at = skipSpace(s, at)
  let behind = skipNode(s, at)
  if at >= stop or s.substr(at, behind - 1).contains(Pragma.substr(0, Pragma.len - 2)): return ""
  var changed = ""
  if s[at] == '.': changed = "(pragmas" & s.substr(at + 1, behind - 1) & Pragma & ")"
  else:
    let first = skipAtom(s, at + 1)
    changed = s.substr(at, first - 1) & Pragma & s.substr(first, behind - 1)
  var first, last = 0
  movable s, behind, start, stop, first, last
  if first > at: return ""
  var left = 0
  let whole = s.substr(first, at - 1) & changed & s.substr(behind, last - 1)
  let part = withoutSpace(whole, whole.len - (last - first), left)
  result = if left > 0: "" else: s.substr(start, first - 1) & part & s.substr(last, stop - 1)

proc overwrite*(s: var string; at: int; changed: string) =
  ## With a text of the same length, such as that of `keepHook`. The rest of a large file is not copied.
  for i in 0 ..< changed.len: s[at + i] = changed[i]

proc rewrite*(file, content: string): bool =
  ## False if that fails, for example on a full disk. Then the file is gone and not cut off, the compiler makes it again.
  result = store(file, content)
  if not result: discard tryRemoveFile(path(file))

proc rewriteOrRaise*(file, content: string) {.raises.} =
  if not rewrite(file, content): raise IOError

proc noInline(s: var string): bool =
  ## Step 1.
  result = false
  const Start = "(proc"
  var at = 0
  while at < s.len:
    if s[at] in {'"', '\''}: at = skipText(s, at)
    elif s[at] == '(' and s.continuesWith(Start, at):
      let name = skipSpace(s, skipAtom(s, at + 1))
      if name + 1 < s.len and s[name] == ':' and isHook(s, name + 1, {'.', '_'}):
        let changed = keepHook(s, at, name)
        if changed.len > 0:
          overwrite s, at, changed
          result = true
      at += Start.len
    else: inc at

proc addTo(s: var string; at, more: int): bool =
  ## Adds `more` to the number at `at`. Spaces behind it are used up if it gets longer.
  var stop = at
  while stop < s.len and s[stop] in {'0'..'9'}: inc stop
  if stop == at: return false
  var number = ""
  try: number = $(parseInt(s.substr(at, stop - 1)) + more)
  except: return false
  while stop - at < number.len and stop < s.len and s[stop] == ' ': inc stop
  s = s.substr(0, at - 1) & number & s.substr(stop)
  result = true

proc makeRoots(s: var string): bool =
  ## Step 2. The start of the file is `(stmts (dce (roots NAME..) (uses PROC NAME..).. (offers ..))`.
  const
    Roots = "(roots"
    Uses = "(uses "
    Place = "(.indexat "
    Index = "(.index@"
  result = false
  let place = s.find(Place)
  let roots = s.find(Roots)
  let index = s.rfind(Index)
  if place < 0 or roots < place or index < roots: return
  let behind = skipNode(s, roots)
  let known = s.substr(roots, behind - 1)
  var added = ""
  var at = skipSpace(s, behind)
  while at + Uses.len < index and s.substr(at, at + Uses.len - 1) == Uses:
    let name = at + Uses.len
    if isHook(s, name, {'.'}):      # the types of a generated hook without a caller can be missing
      let hook = " " & s.substr(name, skipAtom(s, name) - 1)
      if not (known.contains(hook & " ") or known.contains(hook & ")")): added.add hook
    at = skipSpace(s, skipNode(s, at))
  if added.len == 0: return
  # from the end to the start, so that the places stay right
  let first = skipSpace(s, skipAtom(s, index + 1))      # `(x NAME 829)`
  let number = skipSpace(s, skipAtom(s, skipSpace(s, skipAtom(s, first + 1))))
  var changed = s
  if not addTo(changed, number, added.len): return
  changed = changed.substr(0, behind - 2) & added & changed.substr(behind - 1)
  if not addTo(changed, place + Place.len, added.len): return
  s = changed
  result = true

proc keepHooks*(folders: openArray[string]; ending: string; changed: var bool): string =
  ## Changes the files with this ending, `.s.nif` or `.x.nif`. Returns "" or the error message.
  changed = false
  result = ""
  var files: seq[string] = @[]
  try:
    for i in 0 ..< folders.len:
      for kind, file in walkDir(path(folders[i])):
        if kind == pcFile and ($file).endsWith(ending): files.add $file
    sort files
    for file in files:
      var s = readFile(file)
      if (if ending == ".s.nif": noInline(s) else: makeRoots(s)):
        rewriteOrRaise file, s
        changed = true
  except: result = "cannot change the files of the compiler in " & folders[0]
