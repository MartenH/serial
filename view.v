module main

import os
import ui

// view.v draws the window: the tabs, and below them the list of ports or a terminal.

const min_width = 820
const min_height = 300
const tabs_height = 36.0
const toolbar_height = 44.0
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
	mut parts := [app.build_tabs(window.width)]
	tab := app.tabs[app.active]
	if isnil(tab.session) {
		app.area = ui.Rect{}
		parts << app.build_ports(ui.rect(0, tabs_height, window.width, window.height - tabs_height))
	} else {
		parts << app.build_terminal(ui.rect(0, tabs_height, window.width, window.height - tabs_height))
	}
	return ui.screen(color_page, parts)
}

fn (app &App) build_tabs(width f64) ui.Element {
	mut parts := []ui.Element{}
	plus := 34.0
	tab_width := clamp_f((width - plus - 12) / f64(app.tabs.len), 60, 210)
	mut x := 6.0
	for i, tab in app.tabs {
		active := i == app.active
		mut title := 'New terminal'
		mut dot := color_tabs
		if !isnil(tab.session) {
			mut session := tab.session
			session.lock.lock()
			title = session.port.title()
			dot = link_color(session.link)
			session.lock.unlock()
		}
		mut inside := [
			ui.label('', title, ui.rect(24, 0, tab_width - 52, 30), ui.TextStyle{
				color: if active { color_text } else { color_muted }
				size:  13
			}),
			ui.button('close:${tab.id}', '×', ui.rect(tab_width - 28, 5, 20, 20), ui.BoxStyle{
				transparent: true
			}, ui.TextStyle{ color: color_muted, size: 16, align: .center }),
		]
		if !isnil(tab.session) {
			inside << ui.view('', ui.rect(11, 11, 8, 8), box(dot, 4), [])
		}
		parts << ui.button_view('tab:${tab.id}', ui.rect(x, 6, tab_width - 4, 30), ui.BoxStyle{
			bg:          color_page
			radius:      5
			// Only the active tab looks attached to what is below.
			transparent: !active
		}, inside)
		x += tab_width
	}
	parts << ui.with_tooltip(ui.button('new', '+', ui.rect(x, 6, 28, 28), ui.BoxStyle{
		transparent: true
	}, ui.TextStyle{ color: color_text, size: 20, align: .center }), 'New terminal (Ctrl+Shift+T)')
	return ui.view('tabs', ui.rect(0, 0, width, tabs_height), box(color_tabs, 0), parts)
}

fn link_color(link Link) u32 {
	return match link {
		.connected { color_good }
		.connecting, .waiting { color_wait }
		.disconnected { color_off }
	}
}

fn (app &App) build_ports(frame ui.Rect) ui.Element {
	width := clamp_f(frame.width - 48, 200, 620)
	x := (frame.width - width) / 2
	mut parts := []ui.Element{}
	title := if app.ports.len == 0 { 'No serial port found' } else { 'Select a port' }
	parts << ui.label('', title, ui.rect(x, 28, width, 30), ui.TextStyle{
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
			'Open in another tab'
		} else if used {
			'${settings.baud}  ${settings.frame()}'
		} else {
			''
		}
		rows << ui.button_view('port:${port.path}', ui.rect(0, f64(i) * row_height, width - 14,
			row_height - 8), outlined(0xffffff), [
			ui.view('', ui.rect(14, 23, 8, 8), box(if port.usb { color_good } else { color_off }, 4), []),
			ui.label('', port.title(), ui.rect(34, 7, width - 200, 22), ui.TextStyle{
				color: color_text
				size:  15
				bold:  true
			}),
			ui.label('', port.details(), ui.rect(34, 29, width - 60, 18), text_small),
			ui.label('', hint, ui.rect(width - 164, 7, 136, 22), ui.TextStyle{
				color: color_muted
				size:  12
				align: .right
			}),
		])
	}
	parts << ui.scroll('ports', ui.rect(x, 92, width, imax(int(frame.height) - 104, 40)), color_page,
		rows)
	return ui.view('picker', frame, box(color_page, 0), parts)
}

fn (mut app App) build_terminal(frame ui.Rect) ui.Element {
	mut tab := app.tabs[app.active]
	mut session := tab.session
	pad := 6.0
	area := ui.rect(frame.x + pad, frame.y + toolbar_height + pad, frame.width - 2 * pad - 8,
		frame.height - toolbar_height - status_height - 2 * pad)
	app.area = area
	font := ui.TextStyle{
		size:        app.font_size
		font_family: mono_regular
		color:       color_terminal_text
	}
	app.cell_w = ui.measure_text_width('0'.repeat(100), font) / 100

	session.lock.lock()
	defer { session.lock.unlock() }
	session.vt.resize(imax(int(area.width / app.cell_w), 10), app.rows())
	mut parts := [
		app.build_toolbar(frame.width, session),
		app.build_status(ui.rect(0, frame.height - status_height, frame.width, status_height),
			session, tab),
	]
	mut screen := app.build_screen(tab, &session.vt, font, session.link == .connected)
	screen << build_scrollbar(tab, &session.vt, ui.rect(area.width + pad + 2, 2, 5,
		area.height + 2 * pad - 4))
	parts << ui.draggable_view_with_cursor('terminal', ui.rect(0, toolbar_height, frame.width,
		frame.height - toolbar_height - status_height), box(color_terminal, 0), 'ibeam', screen)
	return ui.view('page', frame, box(color_page, 0), parts)
}

fn (app &App) build_toolbar(width f64, session &Session) ui.Element {
	settings := session.settings
	mut rates := baud_rates.map(it.str())
	if settings.baud.str() !in rates {
		rates << settings.baud.str()
	}
	white := outlined(0xffffff)
	h := 28.0
	flow := flow_titles[imax(flow_ids.index(settings.flow), 0)]
	enter := enter_titles[imax(enter_ids.index(settings.enter), 0)]
	connect := if session.link == .disconnected { 'Connect' } else { 'Disconnect' }
	return ui.view('toolbar', ui.rect(0, 0, width, toolbar_height), box(color_page, 0), [
		ui.with_tooltip(ui.dropdown('baud', settings.baud.str(), rates, ui.rect(8, 8, 112, h),
			white, text_normal), 'Baud rate'),
		ui.with_tooltip(ui.dropdown('frame', settings.frame(), frames, ui.rect(126, 8, 84, h),
			white, text_normal), 'Data bits, parity, stop bits'),
		ui.dropdown('flow', flow, flow_titles, ui.rect(216, 8, 176, h), white, text_normal),
		ui.dropdown('enter', enter, enter_titles, ui.rect(398, 8, 140, h), white, text_normal),
		ui.with_tooltip(ui.checkbox('echo', 'Echo', settings.echo, ui.rect(546, 8, 80, h),
			text_normal), 'Show what you type, for devices that do not send it back'),
		ui.button('clear', 'Clear', ui.rect(width - 182, 8, 64, h), white, text_centered),
		ui.button('connect', connect, ui.rect(width - 112, 8, 104, h), white, text_centered),
	])
}

fn (app &App) build_status(frame ui.Rect, session &Session, tab &Tab) ui.Element {
	name := session.port.title()
	text := if app.notice != '' {
		app.notice
	} else {
		match session.link {
			.connected { 'Connected to ${name}' }
			.connecting { 'Opening ${name}' }
			.disconnected { 'Disconnected from ${name}' }
			.waiting { '${name}: ${session.problem}. Trying again.' }
		}
	}
	mut parts := [
		ui.view('', ui.rect(12, 9, 8, 8), box(link_color(session.link), 4), []),
		ui.label('status', text, ui.rect(28, 0, frame.width - 300, frame.height), text_small),
		ui.label('', 'received ${size_text(session.received)}   sent ${size_text(session.sent)}',
			ui.rect(frame.width - 262, 0, 250, frame.height), ui.TextStyle{
				color: color_muted
				size:  12
				align: .right
			}),
	]
	if tab.top >= 0 {
		parts << ui.button('follow', 'Back to the end', ui.rect(frame.width - 400, 2, 120,
			frame.height - 4), outlined(0xffffff), ui.TextStyle{
			color: color_accent
			size:  12
			align: .center
		})
	}
	return ui.view('statusbar', frame, box(color_page, 0), parts)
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
fn (app &App) build_screen(tab &Tab, vt &Vt, font ui.TextStyle, live bool) []ui.Element {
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
	for row in 0 .. app.rows() {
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
	if vt.cursor_visible && row >= 0 && row < app.rows() {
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
