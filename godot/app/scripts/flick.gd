class_name Flick
extends RefCounted
# A drag on a button or key of the screen (Arthur 12-24): up = assign it,
# down = turbo on or off, left/right = the turbo's rate. This only tells
# what a finger did; what it means for the button is up to the caller.
#
# Thumbs drift and slide while playing, so a drag counts only if
# - it is long (Omni.settings.flick) and quick: that far within QUICK
#   seconds of the touch; a thumb resting on fire and wandering off is none
# - it is clearly along one axis
# - the button was not being hammered just before
# - it is longer still while the other thumb steers
# and it can be taken back by moving to the start before letting go.

const LENGTHS := {"short": 44.0, "normal": 60.0, "long": 84.0}  # dp; 60 is about a centimetre
const QUICK := 0.35
const HAMMERED := 0.3    # seconds since the button was last let go
const STRAIGHT := 2.0    # along the axis / across it
const STEERING := 1.5    # times the length while a direction is held
const BACK := 0.5        # of the length: nearer than this takes it back
const STEP := 26.0       # dp per step of the rate

var from := Vector2.ZERO
var since := 0.0
var need := 0.0          # 0: not watching (any more)
var way := ""            # "", "up", "down", "side"
var steps := 0           # side: how far, + = right
static var last_up := {}   # button -> when it was let go

static func now() -> float:
	return Time.get_ticks_usec() / 1e6

static func enabled() -> bool:
	return Omni.settings.get("flick", "normal") != "off"

func begin(what: Variant, p: Vector2, steering: bool, t := now()) -> void:
	from = p
	since = t
	way = ""
	steps = 0
	need = 0.0
	if enabled() and t - last_up.get(what, -10.0) > HAMMERED:
		need = LENGTHS.get(Omni.settings.get("flick", "normal"), LENGTHS.normal) * (STEERING if steering else 1.0)

# true when this movement made it a drag: the button must be let go in the game
func move(p: Vector2, side_too: bool, t := now()) -> bool:
	if need == 0.0:
		return false
	var d := p - from
	if way == "side":
		var over := absf(d.x) - need
		steps = 0 if over < -need * BACK else int(signf(d.x)) * (1 + maxi(0, int(over / STEP)))
		return false
	if way != "":
		return false
	if t - since > QUICK:
		need = 0.0
		return false
	if d.length() < need:
		return false
	if absf(d.y) >= STRAIGHT * absf(d.x):
		way = "up" if d.y < 0 else "down"
		return true
	if side_too and absf(d.x) >= STRAIGHT * absf(d.y):
		way = "side"
		steps = int(signf(d.x))
		return true
	need = 0.0   # slanted
	return false

# what letting go at p does now: "", "up", "down" or "side"
func pick(p: Vector2) -> String:
	if way == "side":
		return "side" if steps != 0 else ""
	if way == "":
		return ""
	var along := (p.y - from.y) * (-1.0 if way == "up" else 1.0)
	return way if along >= need * BACK else ""

func end(what: Variant, p: Vector2, t := now()) -> String:
	var got := pick(p)
	# after a drag the button may be dragged again at once (turbo on, off)
	if way == "":
		last_up[what] = t
	else:
		last_up.erase(what)
	need = 0.0
	way = ""
	return got
