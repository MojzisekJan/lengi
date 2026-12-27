# As old.nim, but an empty field is not counted.
var fields = 1
var last = ' '
for c in stdin.readAll():
  if c == ',' and last != ',': inc fields
  last = c
echo fields
