# Copies of constants and literals are written, the originals only read.
import std/syncio

const Primes = [2, 3, 5, 7, 11]

type Name = object
  text: array[8, char]

const First = Name(text: ['t', 'e', 'x', 't', '\0', '\0', '\0', '\0'])

proc change(p: ptr int; value: int) =
  p[] = value

proc main =
  var primes = Primes
  change addr primes[3], 8
  echo Primes[3], " ", primes[3]

  var name = First
  name.text[0] = 'n'
  echo First.text[0], name.text[0]

  var bytes = default(array[8, char])
  let literal = cstring"text"
  copyMem addr bytes[0], cast[pointer](literal), 5
  bytes[0] = 'n'
  echo literal[0], bytes[0]

  let long = "a literal that does not fit into the short form"
  var own = long
  own.add '.'                    # makes a copy of the shared characters
  own[0] = 'A'
  echo long
  echo own

main()
