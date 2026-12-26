# lengi: --leaks
# A cursor variable is captured without a count, so the closure does not keep its object alive.
import std/syncio
type
  Button = ref object
    label: string
    onClick: nil proc () {.closure.}

proc makeButton(label: string): Button =
  let b = Button(label: label, onClick: nil)
  let weak {.cursor.} = b
  b.onClick = proc () {.closure.} =
    echo "clicked ", weak.label
  result = b

proc main =
  let b = makeButton("ok")
  b.onClick()

main()
