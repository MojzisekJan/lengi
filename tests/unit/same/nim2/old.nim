# Counts the fields between commas.
import std/strutils
echo stdin.readAll().split(',').len
