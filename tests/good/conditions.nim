# Every comparison in a condition, signed and unsigned, with and without `else`, with a number on either side.
import std/syncio

proc signed(a, b: int): int =
  result = 0
  if a < b: result += 1
  else: result += 2
  if a <= b: result += 10
  if a > b: result += 100
  else: result += 200
  if a >= b: result += 1000
  if a == b: result += 10000
  else: result += 20000
  if a < 3 and b > -2 or 1 == a: result += 100000
  if not (a <= 3): result += 1000000
  if 3 >= b: result += 10000000

proc unsigned(a, b: uint): int =
  result = 0
  if a < b: result += 1
  else: result += 2
  if a <= b: result += 10
  if a > b: result += 100
  else: result += 200
  if a >= 3'u: result += 1000
  if 3'u > b: result += 10000

proc search(limit: int): int =
  result = 0
  var i = 0
  while true:
    inc i
    if i mod 2 == 0: continue
    if i > limit: break
    result += i

for a in -3 .. 4:
  for b in -3 .. 4: echo signed(a, b), " ", unsigned(cast[uint](a), cast[uint](b))
echo search(10)
