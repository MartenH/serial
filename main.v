module main

import gg
import math
import os
import time
import ui

$if windows && !ui_custom_rendering ? {
	$compile_error('build the serial terminal with `-d ui_custom_rendering`')
}

const usage = 'usage: serial_terminal [port [baud rate]] ...

Without arguments it opens the USB serial port, or shows the list when there are several.

examples:
  serial_terminal COM5
  serial_terminal COM5 115200 COM7 9600
  serial_terminal /dev/ttyUSB0 921600'

// Tab is a terminal, or the list of ports as long as none was picked.
@[heap]
struct Tab {
	id int
mut:
	session &Session = unsafe { nil }
	// top is the first line shown while the user looks at the history, counted as in Pos;
	// -1 follows the text as it arrives.
	top       int = -1
	anchor    Pos
	head      Pos
	selected  bool
	selecting bool
	problem   string
}

struct Request {
	port PortInfo
	baud int // 0: as saved
}

@[heap]
struct App {
mut:
	tabs    []&Tab
	active  int
	next_id int = 1
	ports   []PortInfo
	config  Config
	file    string
	notice  string
	// The place of the terminal in the window and the size of a character.
	area       ui.Rect
	cell_w     f64
	font_size  f64 = 14
	wheel      f64
	last_click i64
	last_pos   Pos
	requests   []Request
}

fn main() {
	requests := parse_args(os.args[1..]) or {
		println(if err.msg() == '' { usage } else { '${err}\n\n${usage}' })
		exit(if err.msg() == '' { 0 } else { 1 })
	}
	file := config_path()
	mut app := &App{
		config:   load_config(file)
		file:     file
		requests: requests
		ports:    list_ports()
	}
	app.new_tab()
	ui.on_window_ready(fn [mut app] (_ voidptr) {
		app.start()
	})
	ui.on_key_event(app.key)
	ui.on_wheel(app.wheel_moved)
	ui.on_mouse_button(app.mouse_button)
	ui.set_window_event_filter(app.filter_event)
	ui.on_window_cleanup(app.stop)
	ui.run_window_with_options(ui.WindowOptions{
		title:        'Serial Terminal'
		width:        app.config.width
		height:       app.config.height
		min_width:    min_width
		min_height:   min_height
		sample_count: 1
		refresh:      .manual
	}, app.build, app.event)
}

fn parse_args(args []string) ![]Request {
	mut requests := []Request{}
	ports := list_ports()
	for i, arg in args {
		if arg in ['-h', '--help'] {
			return error('')
		}
		if i > 0 && requests.last().baud == 0 && arg.len > 0 && arg.bytes().all(it.is_digit()) {
			if arg.int() <= 0 {
				return error('not a baud rate: ${arg}')
			}
			last := requests.pop()
			requests << Request{
				port: last.port
				baud: arg.int()
			}
			continue
		}
		if arg.starts_with('-') || arg == '' {
			return error('not a port: ${arg}')
		}
		known := ports.filter(it.path == arg || it.name.to_lower() == arg.to_lower())
		requests << Request{
			port: if known.len > 0 {
				known[0]
			} else {
				PortInfo{
					path: arg
					name: os.base(arg)
				}
			}
		}
	}
	return requests
}

// start runs once, when there is a window.
fn (mut app App) start() {
	if app.requests.len > 0 {
		for i, request in app.requests {
			if i > 0 {
				app.new_tab()
			}
			app.open(request.port, request.baud)
		}
	} else {
		// With one USB port there is nothing to choose.
		usb := app.ports.filter(it.usb)
		if usb.len == 1 {
			app.open(usb[0], 0)
		}
	}
	spawn app.watch_ports(ui.ui_dispatcher(), app.ports.clone())
}

// watch_ports notices devices being plugged in and unplugged.
fn (mut app App) watch_ports(window ui.UiDispatcher, first []PortInfo) {
	mut known := first.clone()
	for {
		time.sleep(700 * time.millisecond)
		ports := list_ports()
		if ports == known {
			continue
		}
		known = ports.clone()
		if !window.post(fn [mut app, ports] () {
			app.ports = ports
			for mut tab in app.tabs {
				if !isnil(tab.session) {
					tab.session.ports_changed(ports)
				}
			}
		}) {
			return
		}
	}
}

fn (mut app App) stop() {
	for mut tab in app.tabs {
		if !isnil(tab.session) {
			tab.session.close()
		}
	}
	mut config := load_config(app.file)
	if config.width != app.config.width || config.height != app.config.height {
		config.width = app.config.width
		config.height = app.config.height
		save_config(app.file, config) or { eprintln('cannot save the window size: ${err}') }
	}
	// Give the ports time to close: a device may be reset by it, as when the program that
	// used it is done.
	time.sleep(60 * time.millisecond)
}

fn (mut app App) new_tab() {
	app.tabs << &Tab{
		id: app.next_id
	}
	app.next_id++
	app.active = app.tabs.len - 1
}

fn (mut app App) close_tab(index int) {
	if index < 0 || index >= app.tabs.len {
		return
	}
	if !isnil(app.tabs[index].session) {
		app.tabs[index].session.close()
	}
	app.tabs.delete(index)
	if app.active > index || app.active >= app.tabs.len {
		app.active--
	}
	if app.tabs.len == 0 {
		app.new_tab()
	}
}

// tab_of returns the tab in which a port is open, or -1.
fn (app &App) tab_of(port PortInfo) int {
	for i, tab in app.tabs {
		if isnil(tab.session) {
			continue
		}
		mut session := tab.session
		if session.port_now().path == port.path {
			return i
		}
	}
	return -1
}

// open turns the active tab into a terminal on a port, with the settings the port had the
// last time.
fn (mut app App) open(port PortInfo, baud int) {
	at := app.tab_of(port)
	if at >= 0 {
		app.active = at
		return
	}
	mut settings := app.config.settings_for(port.key())
	if baud > 0 {
		settings.baud = baud
	}
	mut tab := app.tabs[app.active]
	tab.session = start_session(port, settings, ui.request_refresh)
	app.remember(port, settings)
}

fn (mut app App) remember(port PortInfo, settings PortSettings) {
	app.config.ports[port.key()] = settings
	app.config.last = settings
	app.notice = ''
	remember_port(app.file, port.key(), settings) or {
		app.notice = 'The settings could not be saved: ${err}'
	}
}

// change applies a change of the settings of the active terminal and saves them.
fn (mut app App) change(settings PortSettings) {
	mut session := app.tabs[app.active].session
	session.set_settings(settings)
	app.remember(session.port_now(), settings)
}

// event receives the clicks on the controls. Their names are in view.v.
fn (mut app App) event(name string) {
	if pointer := ui.parse_pointer_event(name) {
		if pointer.action == 'terminal' {
			app.select_text(pointer.phase, pointer.x, pointer.y)
		}
		return
	}
	if name == 'new' {
		app.new_tab()
		return
	}
	if name.starts_with('tab:') {
		app.active = iclamp(app.index_of(name.all_after(':').int()), 0, app.tabs.len - 1)
		return
	}
	if name.starts_with('close:') {
		app.close_tab(app.index_of(name.all_after(':').int()))
		return
	}
	if name.starts_with('port:') {
		path := name.all_after(':')
		for port in app.ports {
			if port.path == path {
				app.open(port, 0)
				return
			}
		}
		return
	}
	mut tab := app.tabs[app.active]
	if isnil(tab.session) {
		return
	}
	mut session := tab.session
	mut settings := session.settings
	match name {
		'baud' {
			settings.baud = ui.text('baud').int()
			app.change(settings)
		}
		'frame' {
			settings.set_frame(ui.text('frame'))
			app.change(settings)
		}
		'flow' {
			settings.flow = flow_ids[imax(flow_titles.index(ui.text('flow')), 0)]
			app.change(settings)
		}
		'enter' {
			settings.enter = enter_ids[imax(enter_titles.index(ui.text('enter')), 0)]
			app.change(settings)
		}
		'echo' {
			settings.echo = !settings.echo
			app.change(settings)
		}
		'clear' {
			session.lock.lock()
			session.vt.clear()
			session.lock.unlock()
			tab.top = -1
			tab.selected = false
		}
		'connect' {
			if session.link == .disconnected {
				session.connect()
			} else {
				session.disconnect()
			}
		}
		'follow' {
			tab.top = -1
		}
		else {}
	}
}

fn (app &App) index_of(id int) int {
	for i, tab in app.tabs {
		if tab.id == id {
			return i
		}
	}
	return -1
}

// filter_event sees the events of the window first. It takes the typed characters: the
// window has no text fields, so they are always for the terminal.
fn (mut app App) filter_event(e &gg.Event) bool {
	if e.typ != .char {
		return false
	}
	ctrl := e.modifiers & u32(gg.Modifier.ctrl) != 0
	alt := e.modifiers & u32(gg.Modifier.alt) != 0
	// Ctrl+letter is a key, see below. Ctrl and Alt together are AltGr on Windows, which
	// types characters like @ and [ on many keyboards.
	if e.char_code >= 0x20 && e.char_code != 0x7f && ctrl == (ctrl && alt) {
		app.type_text(rune(e.char_code).str().bytes())
	}
	return true
}

fn (mut app App) type_text(data []u8) {
	mut tab := app.tabs[app.active]
	if isnil(tab.session) {
		return
	}
	tab.top = -1
	tab.selected = false
	tab.session.send(data)
}

fn (mut app App) key(e ui.KeyEvent) {
	mut tab := app.tabs[app.active]
	if e.ctrl && !e.alt {
		if e.code == .tab {
			step := if e.shift { app.tabs.len - 1 } else { 1 }
			app.active = (app.active + step) % app.tabs.len
			ui.consume_key()
			return
		}
		if e.shift && e.code == .t {
			app.new_tab()
			ui.consume_key()
			return
		}
		if e.shift && e.code == .w {
			app.close_tab(app.active)
			ui.consume_key()
			return
		}
	}
	if isnil(tab.session) {
		return
	}
	ui.consume_key()
	if e.ctrl && !e.alt {
		// As in Windows Terminal: Ctrl+C copies when text is selected, and is the
		// interrupt character otherwise.
		if (e.code == .c && (e.shift || tab.selected)) || (e.code == .insert && !e.shift) {
			app.copy()
			return
		}
		if e.code == .v {
			app.paste()
			return
		}
		code := control_code(e.code) or { return }
		app.type_text([code])
		return
	}
	if e.shift {
		match e.code {
			.page_up {
				app.scroll_by(-(app.rows() - 1))
				return
			}
			.page_down {
				app.scroll_by(app.rows() - 1)
				return
			}
			.home {
				app.scroll_by(-(max_history + 2 * history_slack))
				return
			}
			.end {
				tab.top = -1
				return
			}
			.insert {
				app.paste()
				return
			}
			else {}
		}
	}
	tab.session.lock.lock()
	app_cursor := tab.session.vt.app_cursor
	enter := tab.session.settings.enter_bytes()
	tab.session.lock.unlock()
	data := if e.code in [.enter, .kp_enter] { enter } else { key_bytes(e.code, app_cursor) }
	if data.len > 0 {
		app.type_text(data)
	}
}

// control_code is the character that Ctrl makes of a key.
fn control_code(code ui.KeyCode) ?u8 {
	n := int(code)
	if n >= int(ui.KeyCode.a) && n <= int(ui.KeyCode.z) {
		return u8(n - int(ui.KeyCode.a) + 1)
	}
	return match code {
		.space, ._2 { u8(0) }
		.left_bracket { u8(0x1b) }
		.backslash { u8(0x1c) }
		.right_bracket { u8(0x1d) }
		.backspace { u8(0x08) }
		else { none }
	}
}

// key_bytes is what a terminal sends for the keys that are not characters.
fn key_bytes(code ui.KeyCode, app_cursor bool) []u8 {
	cursor := if app_cursor { '\x1bO' } else { '\x1b[' }
	text := match code {
		.backspace { '\x7f' }
		.tab { '\t' }
		.escape { '\x1b' }
		.up { cursor + 'A' }
		.down { cursor + 'B' }
		.right { cursor + 'C' }
		.left { cursor + 'D' }
		.home { cursor + 'H' }
		.end { cursor + 'F' }
		.insert { '\x1b[2~' }
		.delete { '\x1b[3~' }
		.page_up { '\x1b[5~' }
		.page_down { '\x1b[6~' }
		.f1 { '\x1bOP' }
		.f2 { '\x1bOQ' }
		.f3 { '\x1bOR' }
		.f4 { '\x1bOS' }
		.f5 { '\x1b[15~' }
		.f6 { '\x1b[17~' }
		.f7 { '\x1b[18~' }
		.f8 { '\x1b[19~' }
		.f9 { '\x1b[20~' }
		.f10 { '\x1b[21~' }
		.f11 { '\x1b[23~' }
		.f12 { '\x1b[24~' }
		else { '' }
	}
	return text.bytes()
}

fn (mut app App) copy() {
	mut tab := app.tabs[app.active]
	if isnil(tab.session) || !tab.selected {
		return
	}
	tab.session.lock.lock()
	text := tab.session.vt.text(tab.anchor, tab.head)
	tab.session.lock.unlock()
	if text != '' && !ui.set_clipboard_text(text) {
		app.notice = 'Could not copy: install xclip, or wl-clipboard under Wayland'
		return
	}
	tab.selected = false
}

fn (mut app App) paste() {
	tab := app.tabs[app.active]
	text := ui.clipboard_text() or { return }
	if isnil(tab.session) || text == '' {
		return
	}
	mut session := tab.session
	session.lock.lock()
	enter := session.settings.enter_bytes()
	brackets := session.vt.paste_brackets
	session.lock.unlock()
	mut data := paste_bytes(text, enter)
	if brackets {
		data.insert(0, '\x1b[200~'.bytes())
		data << '\x1b[201~'.bytes()
	}
	app.type_text(data)
}

// paste_bytes sends the line breaks of pasted text as if Enter was pressed.
fn paste_bytes(text string, enter []u8) []u8 {
	mut out := []u8{cap: text.len}
	for b in text.replace('\r\n', '\n').replace('\r', '\n').bytes() {
		if b == `\n` {
			out << enter
		} else if b >= 0x20 || b == `\t` {
			out << b
		}
	}
	return out
}

fn (app &App) rows() int {
	return imax(int(app.area.height / app.line_h()), 1)
}

// line_h is the height of a line of text. When Windows scales the window, by 150 % say, it
// is a whole number of pixels too, or the lines would be unevenly apart.
fn (app &App) line_h() f64 {
	height := math.ceil(app.font_size * 1.3)
	scale := ui.scale()
	for more in 0 .. 4 {
		pixels := (height + more) * scale
		if math.abs(pixels - math.round(pixels)) < 0.001 {
			return height + more
		}
	}
	return height
}

// scroll_by moves through the history. Reaching the end makes the terminal follow the
// text again.
fn (mut app App) scroll_by(lines int) {
	mut tab := app.tabs[app.active]
	if isnil(tab.session) {
		return
	}
	tab.session.lock.lock()
	last := tab.session.vt.dropped + tab.session.vt.base
	first := tab.session.vt.dropped
	tab.session.lock.unlock()
	top := imax((if tab.top < 0 { last } else { tab.top }) + lines, first)
	tab.top = if top >= last { -1 } else { top }
}

fn (mut app App) wheel_moved(_ f64, dy f64) {
	app.wheel += dy * 3
	lines := int(app.wheel)
	app.wheel -= lines
	if lines != 0 {
		app.scroll_by(-lines)
	}
}

// mouse_button makes the right button copy what is selected, or paste.
fn (mut app App) mouse_button(button int, down bool, x f64, y f64) {
	area := app.area
	if button != 1 || !down || x < area.x || y < area.y || x > area.x + area.width
		|| y > area.y + area.height {
		return
	}
	if app.tabs[app.active].selected {
		app.copy()
	} else {
		app.paste()
	}
}

// pos_at returns the place in the text at a point of the window.
fn (app &App) pos_at(x f64, y f64, first int) Pos {
	row := int((y - app.area.y) / app.line_h())
	col := int((x - app.area.x) / app.cell_w + 0.3)
	return Pos{first + iclamp(row, 0, app.rows() - 1), imax(col, 0)}
}

fn (mut app App) select_text(phase string, x f64, y f64) {
	mut tab := app.tabs[app.active]
	if isnil(tab.session) || app.cell_w <= 0 {
		return
	}
	tab.session.lock.lock()
	defer { tab.session.lock.unlock() }
	vt := &tab.session.vt
	first := if tab.top < 0 { vt.dropped + vt.base } else { tab.top }
	pos := app.pos_at(x, y, first)
	match phase {
		'down' {
			now := time.ticks()
			tab.selected = false
			tab.selecting = true
			tab.anchor = pos
			tab.head = pos
			if now - app.last_click < 400 && pos == app.last_pos {
				tab.anchor, tab.head = vt.word_at(pos)
				tab.selected = tab.anchor != tab.head
				tab.selecting = false
			}
			app.last_click = now
			app.last_pos = pos
		}
		'drag' {
			if tab.selecting {
				tab.head = pos
				tab.selected = tab.anchor != tab.head
			}
		}
		'up' {
			tab.selecting = false
		}
		else {}
	}
}
