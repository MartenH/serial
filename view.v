module main

import os
import ui

// view.v draws the window: panes beside each other, each with its tabs and below them the
// list of ports or a terminal.

const min_width = 820
const min_height = 300
const tabs_height = 36.0
const status_height = 26.0

const color_page = u32(0xf3f5f8)
const color_tabs = u32(0xe2e6ec)
const color_line = u32(0xcfd6df)
const color_text = u32(0x1f2733)
const color_muted = u32(0x667085)
const color_accent = u32(0x2563eb)
const color_good = u32(0x22a35a)
const color_wait = u32(0xe09f1f)
const color_off = u32(0x98a2b3)

const color_terminal = u32(0x14171c)
const color_terminal_text = u32(0xd6dbe4)
const color_selection = u32(0x2f4b7c)

const mono_regular = mono_font('consola.ttf')
const mono_bold = mono_font('consolab.ttf')

// mono_font is the fixed-width font: Consolas, which every Windows has, by its file, as ui
// does not find it by its name. Elsewhere ui picks one, preferably its own Roboto Mono.
fn mono_font(file string) string {
	$if windows {
		path := os.join_path(os.getenv('WINDIR'), 'Fonts', file)
		if os.is_file(path) {
			return path
		}
	}
	return 'Roboto Mono'
}

const text_normal = ui.TextStyle{
	color: color_text
	size:  13
}
const text_small = ui.TextStyle{
	color: color_muted
	size:  12
}
const text_centered = ui.TextStyle{
	color: color_text
	size:  13
	align: .center
}

fn box(bg u32, radius f64) ui.BoxStyle {
	return ui.BoxStyle{
		bg:     bg
		radius: radius
	}
}

fn outlined(bg u32) ui.BoxStyle {
	return ui.BoxStyle{
		bg:            bg
		radius:        5
		border_color:  color_line
		border_left:   1
		border_top:    1
		border_right:  1
		border_bottom: 1
	}
}

fn (mut app App) build() ui.Element {
	window := ui.bounds()
	if window.width >= min_width && window.height >= min_height {
		app.config.width = int(window.width)
		app.config.height = int(window.height)
	}
	app.cell_w = ui.measure_text_width('0'.repeat(100), app.terminal_font()) / 100
	app.place_panes(window.width, window.height)
	mut parts := []ui.Element{}
	for i, mut pane in app.panes {
		tab := pane.tabs[pane.active]
		below := ui.rect(0, tabs_height, pane.frame.width, pane.frame.height - tabs_height)
		content := if isnil(tab.session) {
			pane.area = ui.Rect{}
			app.build_ports(tab, below)
		} else {
			app.build_terminal(mut pane, below, i == app.focus)
		}
		parts << ui.view('pane:${tab.id}', pane.frame, box(color_page, 0), [
			app.build_tabs(pane, i),
			content,
		])
		if i > 0 {
			parts << ui.draggable_view_with_cursor('line:${i - 1}', ui.rect(pane.frame.x - pane_gap,
				0, pane_gap, window.height), box(color_line, 0), ui.cursor_resize_ew, [])
		}
	}
	if app.drag.moving {
		parts << app.build_drag()
	}
	return ui.screen(color_page, parts)
}

fn (app &App) terminal_font() ui.TextStyle {
	return ui.TextStyle{
		size:        app.font_size
		font_family: mono_regular
		color:       color_terminal_text
	}
}

// build_drag shows the tab that is being dragged, and where it goes when it is let go.
fn (app &App) build_drag() []ui.Element {
	mut parts := []ui.Element{}
	if to := app.drop_at(app.drag.id, app.drag.x, app.drag.y) {
		pane := app.panes[to.pane]
		frame := pane.frame
		tabs := app.drag.y < frame.y + tabs_height
		half := frame.width / 2
		place := if tabs {
			ui.rect(frame.x + tab_margin + f64(to.at) * tab_width(frame.width, pane.tabs.len) - 3,
				frame.y + 6, 3, tabs_height - 8)
		} else if to.side < 0 {
			ui.rect(frame.x, frame.y + tabs_height, half, frame.height - tabs_height)
		} else if to.side > 0 {
			ui.rect(frame.x + half, frame.y + tabs_height, half, frame.height - tabs_height)
		} else {
			ui.rect(frame.x, frame.y + tabs_height, frame.width, frame.height - tabs_height)
		}
		parts << ui.view('', place, ui.BoxStyle{
			bg:            color_accent
			opacity:       if tabs { 1.0 } else { 0.25 }
			border_color:  color_accent
			border_left:   1
			border_top:    1
			border_right:  1
			border_bottom: 1
		}, [])
	}
	for tab in app.all_tabs() {
		if tab.id == app.drag.id {
			parts << ui.view('', ui.rect(app.drag.x + 10, app.drag.y + 10, 180, 28), outlined(0xffffff), [
				ui.label('', tab_title(tab), ui.rect(10, 0, 160, 28), text_normal),
			])
		}
	}
	return parts
}

fn tab_title(tab &Tab) string {
	if isnil(tab.session) {
		return 'New terminal'
	}
	mut session := tab.session
	return session.port_now().title()
}

fn (app &App) build_tabs(pane &Pane, number int) ui.Element {
	mut parts := []ui.Element{}
	width := tab_width(pane.frame.width, pane.tabs.len)
	mut x := tab_margin
	for i, tab in pane.tabs {
		active := i == pane.active
		mut on_tab := [
			ui.label('', tab_title(tab), ui.rect(24, 0, width - 52, 30), ui.TextStyle{
				color: if active { color_text } else { color_muted }
				size:  13
			}),
			ui.button('close:${tab.id}', '×', ui.rect(width - 28, 3, 20, 20), ui.BoxStyle{
				transparent: true
			}, ui.TextStyle{ color: color_muted, size: 16, align: .center }),
		]
		if !isnil(tab.session) {
			mut session := tab.session
			session.lock.lock()
			dot := link_color(session.link)
			session.lock.unlock()
			on_tab << ui.view('', ui.rect(11, 11, 8, 8), box(dot, 4), [])
		}
		if active && number == app.focus && app.panes.len > 1 {
			// What is typed goes here.
			on_tab << ui.view('', ui.rect(5, 0, width - 14, 2), box(color_accent, 1), [])
		}
		parts << ui.draggable_view('tab:${tab.id}', ui.rect(x, 6, width - 4, 30), ui.BoxStyle{
			bg:          color_page
			radius:      5
			// Only the active tab looks attached to what is below.
			transparent: !active
		}, on_tab)
		x += width
	}
	clear := ui.BoxStyle{
		transparent: true
	}
	parts << ui.with_tooltip(ui.button('new:${number}', '+', ui.rect(x, 4, 28, 28), clear, ui.TextStyle{
		color: color_text
		size:  20
		align: .center
	}), 'New terminal (Ctrl+Shift+T)')
	if app.has_room(app.panes.len + 1) {
		stroke := ui.ShapeStyle{
			stroke:       color_text
			stroke_width: 1.5
		}
		parts << ui.with_tooltip(ui.button_view('split:${number}', ui.rect(x + 30, 6, 28, 28),
			clear, [
				ui.shape('', ui.rect(6, 7, 16, 14), ui.path_rounded_rect(ui.rect(1, 1, 14, 12), 2), stroke),
				ui.shape('', ui.rect(6, 7, 16, 14), ui.path_polyline([
					ui.path_point(8, 1),
					ui.path_point(8, 13),
				],
					false), stroke),
			]), 'Side by side (Ctrl+Shift+D), or drag a tab to the side')
	}
	return ui.view('tabs:${number}', ui.rect(0, 0, pane.frame.width, tabs_height), box(color_tabs, 0),
		parts)
}

fn link_color(link Link) u32 {
	return match link {
		.connected { color_good }
		.connecting, .waiting { color_wait }
		.disconnected { color_off }
	}
}

fn (app &App) build_ports(tab &Tab, frame ui.Rect) ui.Element {
	width := clamp_f(frame.width - 48, 200, 620)
	x := (frame.width - width) / 2
	mut parts := []ui.Element{}
	title := if app.ports.len == 0 { 'No serial port found' } else { 'Select a port' }
	parts << ui.label('', title, ui.rect(x, 20, width, 40), ui.TextStyle{
		color: color_text
		size:  20
		bold:  true
	})
	parts << ui.label('', 'Plug in a USB device and it shows up here.', ui.rect(x, 58, width, 22),
		text_small)
	mut rows := []ui.Element{}
	row_height := 62.0
	for i, port in app.ports {
		in_use := app.tab_of(port) >= 0
		settings := app.config.settings_for(port.key())
		used := port.key() in app.config.ports
		hint := if in_use {
			'Already open'
		} else if used {
			'${settings.baud}  ${settings.frame()}'
		} else {
			''
		}
		rows << ui.button_view('port:${tab.id}:${port.path}', ui.rect(0, f64(i) * row_height, width - 14,
			row_height - 8), outlined(0xffffff), [
			ui.view('', ui.rect(14, 23, 8, 8), box(if port.usb { color_good } else { color_off }, 4), []),
			ui.label('', port.title(), ui.rect(34, 3, width - 200, 28), ui.TextStyle{
				color: color_text
				size:  15
				bold:  true
			}),
			ui.label('', port.details(), ui.rect(34, 27, width - 60, 22), text_small),
			ui.label('', hint, ui.rect(width - 164, 3, 136, 28), ui.TextStyle{
				color: color_muted
				size:  12
				align: .right
			}),
		])
	}
	parts << ui.scroll('ports:${tab.id}', ui.rect(x, 92, width, imax(int(frame.height) - 104, 40)), color_page,
		rows)
	return ui.view('picker:${tab.id}', frame, box(color_page, 0), parts)
}

fn (app &App) build_terminal(mut pane Pane, frame ui.Rect, focused bool) ui.Element {
	tab := pane.tabs[pane.active]
	mut session := tab.session
	session.lock.lock()
	defer { session.lock.unlock() }
	toolbar := build_toolbar(tab, frame.width, session)
	top := toolbar.frame.height
	pad := 6.0
	area := ui.rect(pane.frame.x + pad, frame.y + top + pad, frame.width - 2 * pad - 8,
		frame.height - top - status_height - 2 * pad)
	pane.area = area
	session.vt.resize(imax(int(area.width / app.cell_w), 10), app.rows(pane))
	mut screen := app.build_screen(pane, &session.vt, focused && session.link == .connected)
	screen << build_scrollbar(tab, &session.vt, ui.rect(area.width + pad + 2, 2, 5,
		area.height + 2 * pad - 4))
	return ui.view('page:${tab.id}', frame, box(color_page, 0), [
		toolbar,
		app.build_status(ui.rect(0, frame.height - status_height, frame.width, status_height),
			session, tab, focused),
		ui.draggable_view_with_cursor('terminal:${tab.id}', ui.rect(0, top, frame.width,
			frame.height - top - status_height), box(color_terminal, 0), 'ibeam', screen),
	])
}

// Row places the controls of the toolbar beside each other, and on a next line when the pane
// is too narrow.
struct Row {
	width f64
	first f64 // the end of the first line, which has buttons on the right
mut:
	x f64 = 8
	y f64 = 8
}

fn (mut r Row) next(width f64) ui.Rect {
	end := if r.y == 8 { r.first } else { r.width - 8 }
	if r.x > 8 && r.x + width > end {
		r.x = 8
		r.y += control_height + 6
	}
	place := ui.rect(r.x, r.y, width, control_height)
	r.x += width + 6
	return place
}

const control_height = 28.0

// build_toolbar shows the baud rate. The other settings are the same for nearly every device:
// they are behind the button next to it, which has another color when they are not.
fn build_toolbar(tab &Tab, width f64, session &Session) ui.Element {
	id := tab.id
	settings := session.settings
	mut rates := baud_rates.map(it.str())
	if settings.baud.str() !in rates {
		rates << settings.baud.str()
	}
	connect := if session.link == .disconnected { 'Connect' } else { 'Disconnect' }
	white := outlined(0xffffff)
	mut row := Row{
		width: width
		first: width - 188
	}
	mut parts := []ui.Element{}
	parts << ui.label('', 'Baud', row.next(44), text_normal)
	parts << dropdown('baud:${id}', settings.baud.str(), rates, row.next(112), 'Baud rate')
	unusual := settings.unusual()
	parts << ui.with_tooltip(ui.button('more:${id}', if tab.more { '−' } else { '+' }, row.next(control_height),
		white, ui.TextStyle{
			color: if tab.more || unusual.len == 0 { color_text } else { color_accent }
			size:  16
			align: .center
		}), if tab.more {
		'Hide these settings'
	} else {
		'More settings: ' + [settings.frame(), settings.flow_title(), settings.enter_title()].join(', ') +
			if settings.echo { ', Echo' } else { '' }
	})
	if tab.more {
		parts << dropdown('frame:${id}', settings.frame(), frames, row.next(76), 'Data bits, parity, stop bits')
		parts << dropdown('flow:${id}', settings.flow_title(), flow_titles, row.next(164), '')
		parts << dropdown('enter:${id}', settings.enter_title(), enter_titles, row.next(138), '')
		parts << ui.with_tooltip(ui.checkbox('echo:${id}', 'Echo', settings.echo, row.next(64), text_normal),
			'Show what you type, for devices that do not send it back')
	} else if unusual.len > 0 && row.first - row.x > 40 {
		parts << ui.label('', unusual.join('   '), ui.rect(row.x + 4, row.y, row.first - row.x - 4,
			control_height), ui.TextStyle{
			...text_small
			color: color_accent
		})
	}
	parts << ui.button('clear:${id}', 'Clear', ui.rect(width - 182, 8, 64, control_height), white,
		text_centered)
	parts << ui.button('connect:${id}', connect, ui.rect(width - 112, 8, 104, control_height), white,
		text_centered)
	return ui.view('toolbar:${id}', ui.rect(0, 0, width, row.y + control_height + 8), box(color_page, 0),
		parts)
}

// dropdown is that of ui with another arrow: the tip of its own one is missing, as it is drawn
// in two pieces.
fn dropdown(id string, value string, values []string, frame ui.Rect, tip string) []ui.Element {
	right := frame.x + frame.width
	middle := frame.y + frame.height / 2
	return [
		ui.with_tooltip(ui.dropdown(id, value, values, frame, outlined(0xffffff), text_normal), tip),
		ui.view('', ui.rect(right - 26, middle - 8, 20, 16), box(0xffffff, 0), []),
		ui.shape('', ui.rect(right - 24, middle - 6, 14, 12), ui.path_polyline([
			ui.path_point(2, 3.5),
			ui.path_point(7, 8.5),
			ui.path_point(12, 3.5),
		], false), ui.ShapeStyle{
			stroke:       color_text
			stroke_width: 1.6
		}),
	]
}

fn (app &App) build_status(frame ui.Rect, session &Session, tab &Tab, focused bool) ui.Element {
	name := session.port.title()
	text := if app.notice != '' && focused {
		app.notice
	} else {
		match session.link {
			.connected { 'Connected to ${name}' }
			.connecting { 'Opening ${name}' }
			.disconnected { 'Disconnected from ${name}' }
			.waiting { '${name}: ${session.problem}. Trying again.' }
		}
	}
	counts := 'received ${size_text(session.received)}   sent ${size_text(session.sent)}'
	mut right := frame.width - 12 - ui.measure_text_width(counts, text_small) - 4
	mut parts := [
		ui.label('', counts, ui.rect(right, 0, frame.width - 12 - right, frame.height), ui.TextStyle{
			...text_small
			align: .right
		}),
		ui.view('', ui.rect(12, 9, 8, 8), box(link_color(session.link), 4), []),
	]
	if tab.top >= 0 {
		right -= 128
		parts << ui.button('follow:${tab.id}', 'Back to the end', ui.rect(right, 2, 120, frame.height - 4),
			outlined(0xffffff), ui.TextStyle{
				color: color_accent
				size:  12
				align: .center
			})
	}
	parts << ui.label('status:${tab.id}', text, ui.rect(28, 0, imax(int(right) - 40, 10), frame.height),
		text_small)
	return ui.view('statusbar:${tab.id}', frame, box(color_page, 0), parts)
}

fn size_text(n u64) string {
	if n < 10_000 {
		return '${n} B'
	}
	if n < 10_000_000 {
		return '${f64(n) / 1000:.1f} kB'
	}
	return '${f64(n) / 1_000_000:.1f} MB'
}

// build_screen makes the visible lines: a background for every run of cells that has one,
// and a label for every run of characters in the same style.
fn (app &App) build_screen(pane &Pane, vt &Vt, live bool) []ui.Element {
	tab := pane.tabs[pane.active]
	font := app.terminal_font()
	rows := app.rows(pane)
	mut under := []ui.Element{}
	mut over := []ui.Element{}
	first := if tab.top < 0 { vt.dropped + vt.base } else { imax(tab.top, vt.dropped) }
	line_h := app.line_h()
	left := 6.0
	from, to := if tab.head.before(tab.anchor) {
		tab.head, tab.anchor
	} else {
		tab.anchor, tab.head
	}
	for row in 0 .. rows {
		number := first + row
		line := vt.line_at(number)
		y := 6 + f64(row) * line_h
		if tab.selected && number >= from.line && number <= to.line {
			a := if number == from.line { imin(from.col, vt.cols) } else { 0 }
			b := if number == to.line { imin(to.col, vt.cols) } else { vt.cols }
			if b > a {
				under << ui.view('', ui.rect(left + f64(a) * app.cell_w, y, f64(b - a) * app.cell_w,
					line_h), box(color_selection, 0), [])
			}
		}
		n := imin(line.cells.len, vt.cols)
		mut x := 0
		for x < n {
			style := line.cells[x].style
			start := x
			mut text := []rune{}
			for x < n && line.cells[x].style == style {
				ch := line.cells[x].ch
				// The font may lack a character outside of the Latin ranges, and the
				// one that is used instead has another width: such characters get a
				// label of their own, so that what follows stays in its column.
				if ch > 0x24f {
					if text.len > 0 {
						break
					}
					text << ch
					x++
					break
				}
				text << ch
				x++
			}
			mut fg := if style.fg == default_color { color_terminal_text } else { style.fg }
			mut bg := if style.bg == default_color { color_terminal } else { style.bg }
			if style.inverse {
				fg, bg = bg, fg
			}
			if style.dim {
				fg = mix(fg, bg)
			}
			place := ui.rect(left + f64(start) * app.cell_w, y, f64(x - start) * app.cell_w, line_h)
			if bg != color_terminal {
				// Below a selection, which is drawn after it.
				under.insert(0, ui.view('', place, box(bg, 0), []))
			}
			shown := text.string().trim_right(' ')
			if shown == '' && !style.underline {
				continue
			}
			over << ui.label('', if style.underline { text.string() } else { shown }, ui.rect(place.x, y - 4,
				place.width + 40, line_h + 8), ui.TextStyle{
				...font
				font_family: if style.bold { mono_bold } else { mono_regular }
				color:       fg
				bold:        style.bold
				underline:   style.underline
			})
		}
	}
	row := vt.dropped + vt.base + vt.cur.y - first
	if vt.cursor_visible && row >= 0 && row < rows {
		place := ui.rect(left + f64(vt.cur.x) * app.cell_w, 6 + f64(row) * line_h, app.cell_w, line_h)
		under << ui.view('', place, ui.BoxStyle{
			bg:            0x8b95a7
			transparent:   !live
			border_color:  0x8b95a7
			border_left:   1
			border_top:    1
			border_right:  1
			border_bottom: 1
		}, [])
	}
	under << over
	return under
}

// build_scrollbar shows where in the history the window is.
fn build_scrollbar(tab &Tab, vt &Vt, frame ui.Rect) []ui.Element {
	total := vt.base + vt.rows
	if vt.base == 0 {
		return []
	}
	first := if tab.top < 0 { vt.base } else { imax(tab.top - vt.dropped, 0) }
	height := clamp_f(frame.height * vt.rows / total, 24, frame.height)
	y := (frame.height - height) * f64(first) / f64(vt.base)
	return [
		ui.view('', ui.rect(frame.x, frame.y + y, frame.width, height), box(0x4a5261, 2), []),
	]
}

fn mix(a u32, b u32) u32 {
	return ((a >> 1) & 0x7f7f7f) + ((b >> 1) & 0x7f7f7f)
}

fn clamp_f(v f64, low f64, high f64) f64 {
	return if v < low {
		low
	} else if v > high {
		high
	} else {
		v
	}
}
