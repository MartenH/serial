module main

import json2
import os

// settings.v keeps the settings of every port that was used, and what was open, in one JSON file.

// PortSettings has the usual settings of a USB serial port as its defaults.
struct PortSettings {
mut:
	baud      int    = 115200
	data_bits int    = 8
	parity    string = 'N' // N, E or O
	stop_bits int    = 1
	flow      string = 'none' // none, rtscts or xonxoff
	enter     string = 'cr'   // what the Enter key sends: cr, lf or crlf
	echo      bool // show what is typed, for devices that do not send it back
}

// SavedPane is a pane with the ports that are open in its tabs.
struct SavedPane {
mut:
	share  f64 = 1
	active int
	ports  []PortInfo
}

struct Config {
mut:
	width     int    = 960
	height    int    = 620
	theme     string = 'mixed' // light, dark or mixed: light with a dark terminal
	font_size int    = 14    // of the text in the terminals
	// panes is what was open the last time, and focus the pane that was in use.
	panes []SavedPane
	focus int
	// last is what a port that was never used before starts with.
	last  PortSettings
	ports map[string]PortSettings
}

const baud_rates = [1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400, 460800, 921600,
	1000000, 1500000, 2000000, 3000000]
const frames = ['8N1', '8E1', '8O1', '8N2', '7E1', '7O1', '7N1', '7N2']
const flow_ids = ['none', 'rtscts', 'xonxoff']
const flow_titles = ['No flow control', 'RTS/CTS', 'XON/XOFF']
const enter_ids = ['cr', 'lf', 'crlf']
const enter_titles = ['Enter: CR', 'Enter: LF', 'Enter: CR LF']

fn (s PortSettings) frame() string {
	return '${s.data_bits}${s.parity}${s.stop_bits}'
}

fn (mut s PortSettings) set_frame(frame string) {
	if frame in frames {
		s.data_bits = int(frame[0] - `0`)
		s.parity = frame[1..2]
		s.stop_bits = int(frame[2] - `0`)
	}
}

// unusual lists the settings, other than the baud rate, that are not the usual ones.
fn (s PortSettings) unusual() []string {
	usual := PortSettings{}
	mut out := []string{}
	if s.frame() != usual.frame() {
		out << s.frame()
	}
	if s.flow != usual.flow {
		out << s.flow_title()
	}
	if s.enter != usual.enter {
		out << s.enter_title()
	}
	if s.echo {
		out << 'Echo'
	}
	return out
}

fn (s PortSettings) flow_title() string {
	return flow_titles[imax(flow_ids.index(s.flow), 0)]
}

fn (s PortSettings) enter_title() string {
	return enter_titles[imax(enter_ids.index(s.enter), 0)]
}

fn (s PortSettings) enter_bytes() []u8 {
	return match s.enter {
		'lf' { [u8(`\n`)] }
		'crlf' { [u8(`\r`), `\n`] }
		else { [u8(`\r`)] }
	}
}

// valid replaces what the program cannot use: the file may have been edited by hand.
fn (s PortSettings) valid() PortSettings {
	ok := PortSettings{}
	return PortSettings{
		baud:      if s.baud > 0 { s.baud } else { ok.baud }
		data_bits: if s.data_bits in [5, 6, 7, 8] { s.data_bits } else { ok.data_bits }
		parity:    if s.parity in ['N', 'E', 'O'] { s.parity } else { ok.parity }
		stop_bits: if s.stop_bits in [1, 2] { s.stop_bits } else { ok.stop_bits }
		flow:      if s.flow in flow_ids { s.flow } else { ok.flow }
		enter:     if s.enter in enter_ids { s.enter } else { ok.enter }
		echo:      s.echo
	}
}

fn config_path() string {
	dir := os.config_dir() or { os.home_dir() }
	return os.join_path(dir, 'serial-terminal', 'settings.json')
}

// load_config never fails: without a readable file, everything has its default.
fn load_config(path string) Config {
	text := os.read_file(path) or { return Config{} }
	mut config := json2.decode[Config](text) or {
		eprintln('${path}: ${err}')
		// Keep what is there: the next change of a setting writes a new file.
		os.cp(path, path + '.broken') or {}
		return Config{}
	}
	config.last = config.last.valid()
	for key, settings in config.ports {
		config.ports[key] = settings.valid()
	}
	mut panes := []SavedPane{}
	for pane in config.panes {
		ports := pane.ports.filter(it.path != '')
		if ports.len > 0 {
			panes << SavedPane{
				share:  if pane.share > 0 { pane.share } else { 1 }
				active: iclamp(pane.active, 0, ports.len - 1)
				ports:  ports
			}
		}
	}
	config.panes = panes
	config.focus = iclamp(config.focus, 0, imax(panes.len - 1, 0))
	if config.theme !in theme_ids {
		config.theme = Config{}.theme
	}
	config.font_size = iclamp(config.font_size, min_font, max_font)
	config.width = iclamp(config.width, min_width, 8000)
	config.height = iclamp(config.height, min_height, 8000)
	return config
}

fn (c Config) settings_for(key string) PortSettings {
	return c.ports[key] or { c.last }
}

// save_config writes the file anew and then moves it into place, so that it is never
// half written.
fn save_config(path string, config Config) ! {
	os.mkdir_all(os.dir(path))!
	temp := '${path}.${os.getpid()}'
	os.write_file(temp, json2.encode(config, prettify: true))!
	os.mv(temp, path)!
}

// remember_port saves the settings of one port. It reads the file again first, because
// another window may have saved the settings of another port.
fn remember_port(path string, key string, settings PortSettings) ! {
	mut config := load_config(path)
	config.ports[key] = settings
	config.last = settings
	save_config(path, config)!
}

// remember_panes saves what is open.
fn remember_panes(path string, panes []SavedPane, focus int) ! {
	mut config := load_config(path)
	config.panes = panes
	config.focus = focus
	save_config(path, config)!
}

// remember_look saves the theme and the size of the text.
fn remember_look(path string, theme string, font_size int) ! {
	mut config := load_config(path)
	config.theme = theme
	config.font_size = font_size
	save_config(path, config)!
}
