class_name Marquee
extends Control
# One line of text that flows sideways like a banner when it does not fit:
# it rests at the start, runs out to the left with a second copy behind it,
# and rests again. Text that fits stays still.

const REST := 1.5      # s at the start of each round
const SPEED := 50.0    # dp/s
const GAP := 56.0      # dp between the end of the text and the next copy

var text := "":
	set(t):
		if t != text:
			text = t
			fit()
# shown instead of text when text does not fit (it flows anyway then)
var full_text := "":
	set(t):
		if t != full_text:
			full_text = t
			fit()
var flowing := false
var time := 0.0
var first: Label
var second: Label

func _init(label: Label) -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	first = label
	second = label.duplicate()
	for l in [first, second]:
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.minimum_size_changed.connect(update_minimum_size)
		add_child(l)
	text = label.text
	resized.connect(fit)

func _ready() -> void:
	fit()

func _get_minimum_size() -> Vector2:
	return Vector2(0, first.get_combined_minimum_size().y)

func fit() -> void:
	if not is_inside_tree():
		return
	first.text = text
	flowing = first.get_minimum_size().x > size.x
	if flowing and full_text != "":
		first.text = full_text
	second.text = first.text
	second.visible = flowing
	for l in [first, second]:
		l.size = l.get_minimum_size()
	time = 0.0
	place()
	set_process(flowing)

# dp from one copy to the next, the length of a round
func stride() -> float:
	return first.size.x + GAP

func place() -> void:
	var x := maxf(0.0, time - REST) * SPEED if flowing else 0.0
	first.position.x = -x
	second.position.x = stride() - x

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	time = fmod(time + delta, REST + stride() / SPEED)
	place()
