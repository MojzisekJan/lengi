proc odd(n: int): bool

proc even(n: int): bool = not odd(n + 1)

proc odd(n: int): bool = not even(n + 1)

discard even(0)
