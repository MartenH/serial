module main

import math
import ui

// menu.v has the lists that dropdowns open, and the panel with the settings of the program. ui
// has dropdowns too, but their lists are always white.

const menu_row = 26.0

// Menu is the open list of a dropdown.
struct Menu {
mut:
	id     string // the dropdown, or '' when no list is open
	value  string
	values []string
	chosen int // what Enter takes
	// by_key is true after an arrow key: the list may scroll under a mouse that lies still.
	by_key bool
	shown  bool    // the dropdown is still in the window
	frame  ui.Rect // the place of the dropdown in the window, and that of its list
	list   ui.Rect
}

// dropdown shows a value, and when its list is open, tells where that goes. `inside` is the
// place in the window of what the dropdown is in.
fn (mut app App) dropdown(id string, value string, values []string, frame ui.Rect, inside ui.Rect, tip string) ui.Element {
	open := app.menu.id == id
	if open {
		if app.menu.values.len == 0 {
			app.menu.chosen = imax(values.index(value), 0)
			ui.scroll_to_offset('choices', f64(app.menu.chosen - 2) * menu_row)
		}
		app.menu.values = values
		app.menu.value = value
		app.menu.shown = true
		app.menu.frame = ui.rect(inside.x + frame.x, inside.y + frame.y, frame.width, frame.height)
	}
	look := app.theme.outlined()
	return ui.with_tooltip(ui.button_view(id, frame, ui.BoxStyle{
		...look
		border_color: if open { app.theme.accent } else { app.theme.line }
	}, [
		ui.label('', value, ui.rect(10, 0, frame.width - 36, frame.height), app.theme.normal()),
		ui.shape('', ui.rect(frame.width - 24, frame.height / 2 - 6, 14, 12), ui.path_polyline([
			ui.path_point(2, 3.5),
			ui.path_point(7, 8.5),
			ui.path_point(12, 3.5),
		], false), ui.ShapeStyle{
			stroke:       app.theme.text
			stroke_width: 1.6
		}),
	]), if open { '' } else { tip })
}

// build_menu is the open list, over everything else.
fn (mut app App) build_menu(window ui.Rect) []ui.Element {
	if app.menu.id == '' {
		return []
	}
	if !app.menu.shown {
		// Its dropdown is gone, with its tab for example.
		app.menu = Menu{}
		return []
	}
	frame := app.menu.frame
	top := frame.y + frame.height + 3
	height := math.min(f64(app.menu.values.len) * menu_row + 8, window.height - top - 4)
	app.menu.list = ui.rect(frame.x, top, frame.width, height)
	mut rows := []ui.Element{}
	for i, value in app.menu.values {
		mut parts := [
			ui.label('', value, ui.rect(26, 0, frame.width - 36, menu_row), app.theme.normal()),
		]
		if value == app.menu.value {
			parts << check_mark(ui.rect(7, 6, 14, 14), app.theme.text)
		}
		rows << ui.Element{
			...ui.button_view('pick:${i}', ui.rect(3, f64(i) * menu_row, frame.width - 8, menu_row), ui.BoxStyle{
				bg:          app.theme.chosen
				radius:      4
				transparent: i != app.menu.chosen
			}, parts)
			hoverable: true
		}
	}
	place := ui.rect(1, 4, frame.width - 2, height - 8)
	return [
		ui.draggable_view('menu:0', app.menu.list, app.theme.floating(), [
			if place.height < f64(rows.len) * menu_row {
				ui.scroll('choices', place, app.theme.control, rows)
			} else {
				ui.view('', place, box(app.theme.control, 0), rows)
			},
		]),
	]
}

// floating is how something looks that is over the rest of the window.
fn (t &Theme) floating() ui.BoxStyle {
	return ui.BoxStyle{
		...t.outlined()
		shadow: ui.BoxShadow{
			color:   0
			opacity: if t.dark { 0.5 } else { 0.18 }
			y:       3
			blur:    10
		}
	}
}

fn check_mark(frame ui.Rect, color u32) ui.Element {
	w, h := frame.width, frame.height
	return ui.shape('', frame, ui.path_polyline([
		ui.path_point(w * 0.2, h * 0.52),
		ui.path_point(w * 0.42, h * 0.74),
		ui.path_point(w * 0.82, h * 0.28),
	], false), ui.ShapeStyle{
		stroke:       color
		stroke_width: 1.8
	})
}

fn (app &App) checkbox(id string, title string, checked bool, frame ui.Rect, tip string) ui.Element {
	look := app.theme.outlined()
	y := (frame.height - 18) / 2
	return ui.with_tooltip(ui.button_view(id, frame, ui.BoxStyle{ transparent: true }, [
		ui.view('', ui.rect(0, y, 18, 18), ui.BoxStyle{
			...look
			radius:       4
			bg:           if checked { app.theme.accent } else { look.bg }
			border_color: if checked { app.theme.accent } else { app.theme.muted }
		}, if checked {
			[check_mark(ui.rect(2, 2, 14, 14), app.theme.control)]
		} else {
			[]ui.Element{}
		}),
		ui.label('', title, ui.rect(25, 0, frame.width - 25, frame.height), app.theme.normal()),
	]), tip)
}

fn (mut app App) menu_key(code ui.KeyCode) {
	last := app.menu.values.len - 1
	match code {
		.escape {
			app.menu = Menu{}
		}
		.up, .down {
			step := if code == .up { -1 } else { 1 }
			app.menu.chosen = iclamp(app.menu.chosen + step, 0, last)
			app.menu.by_key = true
			ui.scroll_to_rect('choices', 0, f64(app.menu.chosen) * menu_row, 1, menu_row)
		}
		.enter, .kp_enter {
			app.pick(app.menu.chosen)
		}
		else {}
	}
}

// pick takes a value of the open list.
fn (mut app App) pick(index int) {
	menu := app.menu
	app.menu = Menu{}
	if index < 0 || index >= menu.values.len {
		return
	}
	value := menu.values[index]
	action := menu.id.all_before(':')
	if action == 'theme' {
		app.look(theme_ids[imax(theme_titles.index(value), 0)], app.config.font_size)
		return
	}
	pane, at := app.find(menu.id.all_after(':').int())
	if pane < 0 || isnil(app.panes[pane].tabs[at].session) {
		return
	}
	mut session := app.panes[pane].tabs[at].session
	mut settings := session.settings
	match action {
		'baud' { settings.baud = value.int() }
		'frame' { settings.set_frame(value) }
		'flow' { settings.flow = flow_ids[imax(flow_titles.index(value), 0)] }
		'enter' { settings.enter = enter_ids[imax(enter_titles.index(value), 0)] }
		else {}
	}
	app.change(mut session, settings)
}

// look changes the theme and the size of the text in the terminals, and saves them.
fn (mut app App) look(theme string, font_size int) {
	size := iclamp(font_size, min_font, max_font)
	if theme == app.config.theme && size == app.config.font_size {
		return
	}
	app.config.theme = theme
	app.config.font_size = size
	app.theme = theme_of(theme)
	set_title_bar(app.theme.dark)
	remember_look(app.file, theme, size) or {
		app.notice = 'The settings could not be saved: ${err}'
	}
}

const panel_width = 290.0
const panel_height = 88.0

// build_panel has the settings of the program, which are the same for all ports.
fn (mut app App) build_panel(window ui.Rect) []ui.Element {
	app.panel = ui.rect(window.width - panel_width - 6, tabs_height + 3, panel_width, panel_height)
	size := app.config.font_size
	button := app.theme.outlined()
	sign := ui.TextStyle{
		...app.theme.centered()
		size: 16
	}
	return [
		ui.draggable_view('panel:0', app.panel, app.theme.floating(), [
			ui.label('', 'Font size', ui.rect(12, 11, 80, control_height), app.theme.normal()),
			ui.with_tooltip(ui.button('smaller:0', '−', ui.rect(88, 11, control_height, control_height),
				button, sign), 'Ctrl + mouse wheel works too'),
			ui.label('', size.str(), ui.rect(116, 11, 40, control_height), app.theme.centered()),
			ui.with_tooltip(ui.button('larger:0', '+', ui.rect(156, 11, control_height, control_height),
				button, sign), 'Ctrl + mouse wheel works too'),
			ui.label('', 'Theme', ui.rect(12, 49, 80, control_height), app.theme.normal()),
			app.dropdown('theme:0', theme_titles[imax(theme_ids.index(app.config.theme), 0)], theme_titles,
				ui.rect(88, 49, panel_width - 100, control_height), app.panel, ''),
		]),
	]
}

// gear is the picture on the button that opens the panel.
fn gear(frame ui.Rect, color u32) []ui.Element {
	c := frame.width / 2
	mut points := []ui.PathPoint{}
	for tooth in 0 .. 8 {
		for corner, angle in [-0.30, -0.19, 0.19, 0.30]! {
			turn := (f64(tooth) + angle * 1.27) * math.pi / 4
			radius := if corner in [1, 2] { c - 0.8 } else { c - 2.8 }
			points << ui.path_point(c + radius * math.cos(turn), c + radius * math.sin(turn))
		}
	}
	stroke := ui.ShapeStyle{
		stroke:       color
		stroke_width: 1.4
	}
	return [
		ui.shape('', frame, ui.path_polyline(points, true), stroke),
		ui.shape('', frame, ui.path_ellipse(ui.rect(c - 2.4, c - 2.4, 4.8, 4.8)), stroke),
	]
}
