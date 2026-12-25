# OmniMSX desktop (written by the app on every start; edits are lost).
# F10 or the menu button in the bottom right corner asks the app to open its
# game menu: the app watches the setting omni_request over -control stdio.
if {[catch {user_setting create string omni_request "OmniMSX: request to the app (internal)" ""}]} {}
set omni_request ""

namespace eval omnimsx {
	variable seq 0
	variable last ""
	variable idle 99
	variable layer 0

	proc request {what} {
		variable seq
		variable idle 99
		show 0
		incr seq
		set ::omni_request "$what $seq"
	}

	# Shown for 3 seconds after the mouse moves, like a video player.
	proc show {on} {
		if {[osd exists omni_menu]} {
			osd configure omni_menu -fadeTarget [expr {$on ? 1.0 : 0.0}]
		}
		layer [expr {$on && [mouse_in omni_menu]}]
	}
	proc mouse_in {w} {
		set x 2; set y 2
		catch {lassign [osd info $w -mousecoord] x y}
		expr {0 <= $x && $x <= 1 && 0 <= $y && $y <= 1}
	}
	# The click is only taken while the mouse is over the button, so an
	# MSX mouse elsewhere in the window keeps its clicks.
	proc layer {on} {
		variable layer
		if {$on == $layer} return
		set layer $on
		if {$on} {activate_input_layer omni_menu_layer} else {deactivate_input_layer omni_menu_layer}
	}
	proc tick {} {
		variable last
		variable idle
		set pos ""
		catch {set pos [osd info omni_menu -mousecoord]}
		if {$pos ne "" && $pos ne $last} {
			set last $pos
			set idle 0
		} else {
			incr idle
		}
		show [expr {$idle < 12}]
		after realtime 0.25 omnimsx::tick
	}

	osd create rectangle omni_menu -relx 1.0 -rely 1.0 -x -84 -y -36 -w 76 -h 28 \
		-rgba 0x101217c0 -bordersize 1 -borderrgba 0xffffff40 -alpha 255 \
		-fadePeriod 0.3 -fadeTarget 0.0
	# The menu icon as three bars (the OSD font has no such glyph).
	foreach {i y} {1 8 2 13 3 18} {
		osd create rectangle omni_menu.bar$i -x 11 -y $y -w 16 -h 2 -rgba 0xe8eaf0ff
	}
	osd create text omni_menu.label -x 36 -y 5 -size 14 -rgba 0xe8eaf0ff -text "F10"
	bind -layer omni_menu_layer "mouse button1 down" {omnimsx::request menu}
	bind F10 {omnimsx::request menu}
	after realtime 0.25 omnimsx::tick
}
