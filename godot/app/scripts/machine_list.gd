class_name MachineList
extends RefCounted
# The list of machines to choose from, in the launcher and in the game: the
# one in use on top, then the ones used often, or all of one generation.

const OFTEN := "often"
const KINDS := [[OFTEN, "자주 쓰는"], ["MSX", "MSX"], ["MSX2", "MSX2"], ["MSX2+", "MSX2+"], ["MSXturboR", "turboR"]]
const FEW := 12   # no more than this: all of them, no choice of kind

static func sub_of(m: Dictionary) -> String:
	var type: String = "turboR" if m.type == "MSXturboR" else str(m.type)
	return "%s · %s" % [type, m.year] if m.has("year") else type

# state keeps the chosen kind while the page is on the stack
static func fill(body: VBoxContainer, pages: PageStack, state: Dictionary, list: Array, current: String, word: String, note: String, pick: Callable) -> void:
	var now := Omni.machine_by_id(current)
	if not now.is_empty():
		body.add_child(UI.row(Omni.machine_name(current), sub_of(now), word, func(): pick.call(current), UI.icon("check", 20, UI.FG)))
	body.add_child(UI.caption(note))
	var row_of := func(m): return UI.row(Omni.machine_name(m.id), sub_of(m), "", func(): pick.call(m.id), Control.new())
	var rest := list.filter(func(m): return m.id != current)
	if list.size() <= FEW:
		for m in rest:
			body.add_child(row_of.call(m))
		return
	var often := Omni.frequent_machines().filter(func(id): return id != current)
	var of_kind := func(k: String) -> Array:
		if k != OFTEN:
			return rest.filter(func(m): return m.type == k)
		var out := []
		for id in often:   # most used first
			out.append_array(rest.filter(func(m): return m.id == id))
		return out
	var kinds := KINDS.filter(func(k): return not of_kind.call(k[0]).is_empty())
	var kind: String = state.get("kind", kinds[0][0])
	body.add_child(UI.chips(kinds.map(func(k): return UI.chip(k[1], k[0] == kind, func():
		state["kind"] = k[0]
		pages.refresh()))))
	if kind == OFTEN:
		for m in of_kind.call(kind):
			body.add_child(row_of.call(m))
	else:
		AzIndex.fill(body, of_kind.call(kind), func(m): return Omni.machine_name(m.id), row_of)
