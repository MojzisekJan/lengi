## Tests of `--shortest` and `--switches`. Run it in the root folder of the project, after `build.sh`.

import std / [syncio, os, envvars, strutils]

const
  Out = "nimcache/tshortest.out"
  Folder = "tests/unit/programs/switches/"

{.feature: "assumeSync".}

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tshortest: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc lengi(args: string; before = ""): string =
  ## The exit code, stdout and stderr. `before` is a command of the shell.
  let options = "--color:never --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) & " "
  result = $execShellCmd(before & "bin/lengi " & options & args & " >" & Out & " 2>&1 </dev/null") & "\n"
  try: result.add readFile(Out)
  except: result.add "no output"

proc printed(args: string): string =
  ## The exit code and what the program prints before lengi does. A run that hangs ends after a while.
  let text = lengi(args, "perl -e 'alarm 20; exec @ARGV' ")      # macOS has no timeout command
  result = text.substr(0, text.find("lengi: ") - 1)

proc behind(text, mark: string): string =
  ## The rest of the line.
  let at = text.find(mark)
  if at < 0: return "no " & mark
  result = split(text.substr(at + mark.len), '\n')[0]

proc numbered(text: string): seq[string] =
  ## The choices in the list, without the file.
  result = @[]
  for line in splitLines(text):
    if line.len > 7 and line[5] == '.' and line[4] in {'0'..'9'}: result.add line.substr(7).replace(Folder, "")

proc repeats(what, search, program: string; most: int) =
  ## The search gives the same twice, has at most this many choices, and its option repeats the run.
  let found = lengi(search & " --shortest " & program)
  check what & ", again", lengi(search & " --shortest " & program), found
  let options = behind(found, ", repeat with ")
  let choices = numbered(found)
  check what & ", number of choices", $(choices.len <= most), "true"
  let again = lengi(options & " " & program)
  check what & ", the same list", join(numbered(again), "\n"), join(choices, "\n")
  check what & ", the same exit code", split(again, '\n')[0], split(found, '\n')[0]
  if search.contains("seeds"):
    let own = behind(found, "--switches:")
    for part in split(own, ','):       # each of them is needed
      var fewer: seq[string] = @[]
      for other in split(own, ','):
        if other != part: fewer.add other
      if choices.len == 0: break
      let text = lengi(split(options, " --switches:")[0] & " --switches:" &
                       (if fewer.len > 0: join(fewer, ",") else: "first") & " " & program)
      check what & " without " & part,
        $(behind(text, "lengi: error: ") == behind(found, "lengi: error: ") and
          split(text, '\n')[0] == split(found, '\n')[0]), "false"

repeats "message", "--many-seeds:50", Folder & "publish.nim", 2
repeats "message, all orders", "--all-orders", "tests/bad/weak_message_passing.nim", 1
repeats "count", "--many-seeds:5", Folder & "count.nim", 2
repeats "count, all orders", "--all-orders", Folder & "count.nim", 2
repeats "wake-up", "--many-seeds:100", "tests/bad/deadlock_lost_wakeup.nim", 2
repeats "weak exchange", "--many-seeds:50", "tests/bad/weak_exchange.nim", 1
repeats "three switches", "--all-orders", "tests/bad/orders_three_deep.nim", 3
repeats "few switches", "--all-orders --max-switches:1", Folder & "count.nim", 2
repeats "a race", "--many-seeds:2", "tests/bad/race_mixed.nim", 0

const Turns = Folder & "turns.c "
check "atomic operations without a choice", printed("--switches:first " & Turns & "m"), "0\nsecond\nmessage\n"
check "how long a thread may run", printed("--switches:first " & Turns & "p"), "0\nfirst\nsecond\n"
check "choices of a child", behind(lengi("--many-seeds:2 --shortest " & Turns & "c"), "the error needs ").split(",")[0],
  "0 choices of 0"
var stops = 0
for place in 1 .. 30:       # jumps and calls, a call is done after the stop
  let text = printed("--switches:0." & $place & "s1 " & Turns & "m")
  check "a stop at place " & $place, text, "0\nsecond\nmessage\n"
  if errors > 0: break
  if (try: readFile(Out) except: "").contains(" stops before "): inc stops
check "stops", $(stops > 3), "true"

let easy = lengi("--many-seeds:2 --shortest tests/bad/race_mixed.nim")
check "no choice", $easy.contains("lengi: the error needs 0 choices of "), "true"
check "no choice, option", $easy.contains(" --switches:first\n"), "true"
check "no error", lengi("--many-seeds:2 --shortest tests/good/orders_cond.nim").split("\n")[1],
  "lengi: 2 seeds without an error"
let json = lengi("--format:json --many-seeds:50 --shortest " & Folder & "publish.nim")
check "JSON", $(json.contains("{\"kind\":\"null-access\"") and json.contains("\"switches\":\"") and
  json.contains("{\"note\":\"switches\",\"steps\":[{\"text\":\"") and json.contains("\"chosen\":true")), "true"
const Needs = "2\nlengi: --shortest needs --many-seeds or --all-orders, without --outcomes\n"
check "alone", lengi("--shortest " & Folder & "count.nim"), Needs
check "with --outcomes", lengi("--all-orders --outcomes --shortest " & Folder & "count.nim"), Needs
check "a wrong text", lengi("--switches:1.2 " & Folder & "count.nim"),
  "2\nlengi: cannot use the option --switches:1.2, see lengi --help\n"
check "two ways", lengi("--switches:first --many-seeds:3 " & Folder & "count.nim"),
  "2\nlengi: --switches cannot be used with --many-seeds, --all-orders, --order, --inputs or fuzz\n"
echo "tshortest: ", errors, " errors"
if errors > 0: quit 1
