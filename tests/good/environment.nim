# Changes of the environment are visible to the program itself.
import std/[syncio, envvars]

proc main {.raises.} =
  echo existsEnv("PATH"), " ", getEnv("PATH").len > 0
  echo getEnv("LENGI_TEST_X", "none"), " ", existsEnv("LENGI_TEST_X")
  putEnv "LENGI_TEST_X", "one"
  echo getEnv("LENGI_TEST_X"), " ", existsEnv("LENGI_TEST_X")
  putEnv "LENGI_TEST_X", "a longer value"
  putEnv "LENGI_TEST_Y", ""
  echo getEnv("LENGI_TEST_X"), " ", existsEnv("LENGI_TEST_Y"), " ", getEnv("LENGI_TEST_Y", "default").len
  delEnv "LENGI_TEST_X"
  echo getEnv("LENGI_TEST_X", "gone"), " ", existsEnv("LENGI_TEST_X"), " ", existsEnv("LENGI_TEST_Y")

try: main()
except: echo "error"
