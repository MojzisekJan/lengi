## A fixed set of random programs gives the same output in all builds and in lengi. Run it in the root folder of the project,
## after `build.sh`. The variable NIMONY names the compiler. It takes a few minutes.
import std / [syncio, os, envvars]

const Seeds = "2001-2012"

let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
if execShellCmd(nimony & " c --nimcache:nimcache/gen -o:bin/gen tools/gen.nim") != 0: quit "tseeds: gen does not compile"
if execShellCmd("rm -rf nimcache/tseeds && bin/gen compare " & Seeds & " --nimony:" & nimony & " --out:nimcache/tseeds") != 0:
  quit "tseeds: failed, see nimcache/tseeds"
echo "tseeds: 0 errors"
