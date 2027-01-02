module main

import ui

// panes.v divides the window into panes beside each other. Each has tabs of its own. A tab
// goes to another pane, or to a new one, by dragging it there.

const min_pane = 400.0
const pane_gap = 5.0 // the line between two panes, by which they are resized
const tab_margin = 6.0
const drag_start = 8.0 // how far the mouse moves before a press on a tab is a drag

@[heap]
struct Pane {
mut:
	tabs   []&Tab
	active int
	share  f64 = 1 // of the width of the window, compared to the other panes
	// The place of the pane and of its text in the window.
	frame ui.Rect
	area  ui.Rect
}

// Drag is a tab that is being dragged.
struct Drag {
mut:
	id     int = -1
	from_x f64
	from_y f64
	x      f64
	y      f64
	moving bool
}

// Drop is where a dragged tab goes when it is let go.
struct Drop {
	pane int
	side int // -1 and 1: a new pane on the left and the right of the pane; 0: among its tabs
	at   int // the place among its tabs
}

fn (app &App) pane() &Pane {
	return app.panes[app.focus]
}

// tab is the terminal that gets what is typed.
fn (app &App) tab() &Tab {
	pane := app.pane()
	return pane.tabs[pane.active]
}

fn (app &App) all_tabs() []&Tab {
	mut tabs := []&Tab{}
	for pane in app.panes {
		tabs << pane.tabs
	}
	return tabs
}

// find returns the pane of a tab and the place in it, or -1 and -1.
fn (app &App) find(id int) (int, int) {
	for i, pane in app.panes {
		for j, tab in pane.tabs {
			if tab.id == id {
				return i, j
			}
		}
	}
	return -1, -1
}

// show brings a tab to the front and types into it from now on.
fn (mut app App) show(id int) {
	i, j := app.find(id)
	if i >= 0 {
		app.focus = i
		app.panes[i].active = j
	}
}

// take removes a tab from its pane, and the pane too when that was its last tab.
fn (mut app App) take(id int) ?&Tab {
	i, j := app.find(id)
	if i < 0 {
		return none
	}
	mut pane := app.panes[i]
	tab := pane.tabs[j]
	pane.tabs.delete(j)
	if pane.active > j || pane.active >= pane.tabs.len {
		pane.active = imax(pane.active - 1, 0)
	}
	if pane.tabs.len == 0 {
		app.panes.delete(i)
		if app.panes.len > 0 {
			// The pane beside it takes the room.
			app.panes[imax(i - 1, 0)].share += pane.share
		}
		if app.focus > i || app.focus >= app.panes.len {
			app.focus = imax(app.focus - 1, 0)
		}
	}
	return tab
}

fn (mut app App) close_tab(id int) {
	mut tab := app.take(id) or { return }
	if !isnil(tab.session) {
		tab.session.close()
	}
	if app.panes.len == 0 {
		app.panes << &Pane{}
		app.focus = 0
		app.new_tab()
	}
}

// split_pane shows the active tab in a new pane on the right, if the window is wide enough. A
// tab that is alone stays, and the new pane gets a new tab.
fn (mut app App) split_pane() {
	if !app.has_room(app.panes.len + 1) {
		return
	}
	pane := app.pane()
	if pane.tabs.len > 1 {
		app.drop(app.tab().id, Drop{ pane: app.focus, side: 1 })
		return
	}
	app.insert_pane(app.focus + 1, app.focus)
	app.new_tab()
}

// insert_pane makes an empty pane, which gets half of the room of another one. When that is
// too little, all panes become equally wide.
fn (mut app App) insert_pane(at int, beside int) {
	app.panes[beside].share /= 2
	app.panes.insert(at, &Pane{
		share: app.panes[beside].share
	})
	app.focus = at
	mut sum := 0.0
	for pane in app.panes {
		sum += pane.share
	}
	if app.width * app.panes[at].share / sum < min_pane {
		for mut pane in app.panes {
			pane.share = 1
		}
	}
}

fn (app &App) has_room(panes int) bool {
	return app.width >= f64(panes) * min_pane + f64(panes - 1) * pane_gap
}

// drop puts a tab where it was dragged to.
fn (mut app App) drop(id int, to Drop) {
	from, place := app.find(id)
	if from < 0 {
		return
	}
	target := app.panes[to.pane]
	tab := app.take(id) or { return }
	mut at := app.panes.len
	for i, pane in app.panes {
		if voidptr(pane) == voidptr(target) {
			at = i
		}
	}
	if to.side != 0 {
		app.insert_pane(if to.side < 0 { at } else { at + 1 }, at)
		app.panes[app.focus].tabs << tab
		return
	}
	mut pane := app.panes[at]
	// Its own place was still counted when it was dropped.
	index := if from == to.pane && place < to.at { to.at - 1 } else { to.at }
	pane.tabs.insert(iclamp(index, 0, pane.tabs.len), tab)
	app.show(id)
}

// drop_at returns where a tab goes when it is let go at a point of the window, or none when
// it would stay where it is.
fn (app &App) drop_at(id int, x f64, y f64) ?Drop {
	from, place := app.find(id)
	if from < 0 {
		return none
	}
	alone := app.panes[from].tabs.len == 1
	for i, pane in app.panes {
		frame := pane.frame
		if x < frame.x || x >= frame.x + frame.width || y < frame.y || y >= frame.y + frame.height {
			continue
		}
		if y < frame.y + tabs_height {
			width := tab_width(frame.width, pane.tabs.len)
			at := iclamp(int((x - frame.x - tab_margin) / width + 0.5), 0, pane.tabs.len)
			if i == from && at in [place, place + 1] {
				return none
			}
			return Drop{i, 0, at}
		}
		edge := frame.width * 0.3
		side := if x < frame.x + edge {
			-1
		} else if x >= frame.x + frame.width - edge {
			1
		} else {
			0
		}
		if side != 0 && app.has_room(app.panes.len + if alone { 0 } else { 1 }) {
			// A tab that is alone in its pane is already beside its neighbors.
			if alone && (i == from || i + side == from) {
				return none
			}
			return Drop{i, side, 0}
		}
		return if i == from { none } else { Drop{i, 0, pane.tabs.len} }
	}
	return none
}

// drag_tab follows the mouse from the press on a tab until it is let go.
fn (mut app App) drag_tab(id int, phase string, x f64, y f64) {
	match phase {
		'down' {
			app.show(id)
			app.drag = Drag{
				id:     id
				from_x: x
				from_y: y
			}
		}
		'drag' {
			if app.drag.id != id {
				return
			}
			app.drag.x = x
			app.drag.y = y
			dx, dy := x - app.drag.from_x, y - app.drag.from_y
			if dx * dx + dy * dy > drag_start * drag_start {
				app.drag.moving = true
			}
		}
		'up' {
			moving := app.drag.id == id && app.drag.moving
			app.drag = Drag{}
			if moving {
				if to := app.drop_at(id, x, y) {
					app.drop(id, to)
				}
			}
		}
		else {}
	}
}

// resize_panes moves the line on the right of a pane.
fn (mut app App) resize_panes(left int, x f64) {
	if left < 0 || left + 1 >= app.panes.len {
		return
	}
	// From here on the shares are the widths in the window.
	for mut pane in app.panes {
		pane.share = pane.frame.width
	}
	mut a := app.panes[left]
	mut b := app.panes[left + 1]
	both := a.share + b.share
	if both < 2 * min_pane {
		return
	}
	a.share = clamp_f(x - pane_gap / 2 - a.frame.x, min_pane, both - min_pane)
	b.share = both - a.share
}

// place_panes gives the panes their places in the window.
fn (mut app App) place_panes(width f64, height f64) {
	app.width = width
	widths := divide(app.panes.map(it.share), width - f64(app.panes.len - 1) * pane_gap, min_pane)
	mut x := 0.0
	for i, mut pane in app.panes {
		pane.frame = ui.rect(x, 0, widths[i], height)
		x += widths[i] + pane_gap
	}
}

// divide gives everyone their share of the total in whole numbers, and at least `least` when
// there is enough for that.
fn divide(shares []f64, total f64, least f64) []f64 {
	n := shares.len
	mut out := []f64{len: n}
	mut fixed := []bool{len: n}
	if f64(n) * least >= total {
		for i in 0 .. n {
			out[i] = f64(int(total * (i + 1) / n) - int(total * i / n))
		}
		return out
	}
	for {
		mut rest := total
		mut sum := 0.0
		for i in 0 .. n {
			if fixed[i] {
				rest -= least
			} else {
				sum += shares[i]
			}
		}
		mut again := false
		mut from := 0.0
		for i in 0 .. n {
			if fixed[i] {
				out[i] = least
				continue
			}
			to := from + rest * shares[i] / sum
			out[i] = f64(int(to + 0.5) - int(from + 0.5))
			from = to
			if out[i] < least {
				fixed[i] = true
				again = true
			}
		}
		if !again {
			return out
		}
	}
	return out
}

fn tab_width(pane_width f64, tabs int) f64 {
	// Behind the tabs are the buttons: new, side by side, settings.
	return clamp_f((pane_width - 2 * tab_margin - 94) / f64(tabs), 60, 210)
}
