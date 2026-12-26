# expect: changed-param 18
# lengi: --exclusive
import std / syncio

# `old` is not `var`, but it is large, so the compiler passes a pointer to the global.

type
  State = object
    round: int
    cells: array[16, int]
  Game = ref object
    state: State

proc step(game: Game) {.noinline.} = game.state.round = 2

proc play(old: State; game: Game) {.noinline.} =
  step game
  echo old.round, " ", game.state.round

let game = Game(state: State(round: 1, cells: default(array[16, int])))
play game.state, game
