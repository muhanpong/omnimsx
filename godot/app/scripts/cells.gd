class_name Cells
extends Container
# Keys of one width in columns: the actions and the places of the game menu.
# The columns are worked out from the width at each layout, so they follow a turned phone.

const GAP := 10.0

var plan: Callable   # (width, number of children) -> [columns, columns of the first child]

func _init(how: Callable) -> void:
	plan = how
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

# two columns, or on a wide page two lines
static func even() -> Cells:
	return Cells.new(func(w: float, n: int): return [clampi(int((w + GAP) / (150.0 + GAP)), 2, clampi(ceili(n / 2.0), 2, 5)) if w >= 600.0 else 2, 1])

# the rows of a list side by side, on a wide screen
static func rows(columns: int) -> Cells:
	return Cells.new(func(_w: float, _n: int): return [columns, 1])

# The main action first, twice as wide, all in one line; where there is no
# room for that, four columns that the main action fills up.
static func actions() -> Cells:
	return Cells.new(func(w: float, n: int):
		if (w + GAP) / (n + 1) - GAP >= 70.0:
			return [n + 1, 2]
		return [4, 4 - (n - 1) % 4])

func shown() -> Array:
	return get_children().filter(func(c): return c is Control and c.visible and not c.is_queued_for_deletion())

# [[child, line, column, columns wide], ...] and the height of each line
func places() -> Dictionary:
	var list := shown()
	var p: Array = plan.call(size.x, list.size())
	var out := []
	var heights := []
	var at := 0
	for i in list.size():
		var span: int = p[1] if i == 0 else 1
		if heights.is_empty() or at + span > p[0]:
			heights.append(0.0)
			at = 0
		out.append([list[i], heights.size() - 1, at, span])
		heights[-1] = maxf(heights[-1], list[i].get_combined_minimum_size().y)
		at += span
	return {"columns": p[0], "cells": out, "heights": heights}

func _get_minimum_size() -> Vector2:
	var h := 0.0
	var lines: Array = places().heights
	for x in lines:
		h += x
	return Vector2(0, h + maxf(0.0, lines.size() - 1) * GAP)

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		update_minimum_size()
	elif what == NOTIFICATION_SORT_CHILDREN:
		var p := places()
		var w: float = (size.x - (p.columns - 1) * GAP) / p.columns
		var tops := [0.0]
		for h in p.heights:
			tops.append(tops[-1] + h + GAP)
		for c in p.cells:
			fit_child_in_rect(c[0], Rect2(c[2] * (w + GAP), tops[c[1]], c[3] * w + (c[3] - 1) * GAP, p.heights[c[1]]))
