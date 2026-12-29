module main

import sync
import time

// session.v is one open terminal: a port, its settings, and the thread that talks to it.

enum Link {
	connecting
	connected
	waiting      // could not be opened, or was lost; the thread keeps trying
	disconnected // by the user
}

// Session is shared by the window and the thread of the port. Everything below `lock` may
// only be used while holding it.
@[heap]
struct Session {
	changed fn () = fn () {} // tells the window that there is something new to show
mut:
	lock     &sync.Mutex = sync.new_mutex()
	port     PortInfo
	home     PortInfo // the port when it was open the last time
	settings PortSettings
	link     Link = .connecting
	problem  string // why the port cannot be opened
	vt       Vt
	outgoing []u8
	closed   bool // the thread ends
	// configured is false when the settings changed since they were last applied.
	configured bool
	// present is false when the port is not among the ports of the computer now.
	present  bool = true
	received u64
	sent     u64
}

fn start_session(port PortInfo, settings PortSettings, changed fn ()) &Session {
	mut s := &Session{
		port:     port
		home:     port
		settings: settings
		vt:       new_vt(80, 24)
		changed:  changed
	}
	spawn s.run()
	return s
}

fn (mut s Session) run() {
	for {
		s.lock.lock()
		link := s.link
		port := s.port
		settings := s.settings
		closed := s.closed
		s.configured = true
		s.lock.unlock()
		if closed {
			return
		}
		if link == .disconnected {
			time.sleep(50 * time.millisecond)
			continue
		}
		opened := open_port(port.path, settings) or {
			s.failed(err.msg())
			s.find_again()
			s.pause(500)
			continue
		}
		s.lock.lock()
		if s.link != .disconnected {
			s.link = .connected
		}
		s.home = port
		s.problem = ''
		s.present = true
		s.outgoing = []u8{}
		s.lock.unlock()
		s.changed()
		s.talk(opened) or { s.failed(err.msg()) }
		opened.close()
		s.changed()
	}
}

// pause waits before the next try, but not when there is nothing to wait for any more.
fn (mut s Session) pause(ms int) {
	for _ in 0 .. ms / 50 {
		s.lock.lock()
		stop := s.closed || s.link == .disconnected
		s.lock.unlock()
		if stop {
			return
		}
		time.sleep(50 * time.millisecond)
	}
}

fn (mut s Session) failed(problem string) {
	s.lock.lock()
	news := s.link != .waiting || s.problem != problem
	if s.link != .disconnected {
		s.link = .waiting
		s.problem = problem
	}
	s.lock.unlock()
	if news {
		s.changed()
	}
}

// find_again looks for the device under another port name, which it may have got when it
// was plugged in again.
fn (mut s Session) find_again() {
	port := ports_now([s.home], list_ports())[0]
	s.lock.lock()
	s.port = port
	s.lock.unlock()
}

// talk moves the bytes in both directions until the user disconnects (it returns) or the
// port is lost (it returns an error).
fn (mut s Session) talk(port Port) ! {
	mut buf := []u8{len: 4096}
	for {
		s.lock.lock()
		if s.closed || s.link == .disconnected {
			s.lock.unlock()
			return
		}
		present := s.present
		settings := s.settings
		configured := s.configured
		s.configured = true
		// Small pieces, so that a long paste does not hold up what comes in.
		outgoing := s.outgoing#[..256].clone()
		s.lock.unlock()
		if !present {
			return error('the connection was lost')
		}
		if !configured {
			port.configure(settings)!
		}
		if outgoing.len > 0 {
			n := port.write(outgoing)!
			s.lock.lock()
			// It can be shorter by now: the user can clear it by disconnecting.
			s.outgoing.delete_many(0, imin(n, s.outgoing.len))
			s.sent += u64(n)
			s.lock.unlock()
		}
		n := port.read(mut buf)!
		if n > 0 {
			s.lock.lock()
			s.received += u64(n)
			s.vt.feed(buf[..n])
			s.outgoing << s.vt.reply
			s.vt.reply = []u8{}
			s.lock.unlock()
			s.changed()
		}
	}
}

// send queues what the user typed.
fn (mut s Session) send(data []u8) {
	s.lock.lock()
	defer { s.lock.unlock() }
	if s.link != .connected {
		return
	}
	s.outgoing << data
	if s.settings.echo {
		s.vt.feed(echo_text(data))
	}
}

// echo_text is what typed keys look like when the terminal shows them itself.
fn echo_text(data []u8) []u8 {
	if data.len > 0 && data[0] == 0x1b {
		return []u8{} // an arrow key or the like
	}
	mut out := []u8{cap: data.len + 2}
	for i, b in data {
		match b {
			`\r` {
				out << [u8(`\r`), `\n`]
			}
			`\n` {
				if i == 0 || data[i - 1] != `\r` {
					out << [u8(`\r`), `\n`]
				}
			}
			0x08, 0x7f {
				out << [u8(0x08), ` `, 0x08]
			}
			else {
				if b >= 0x20 {
					out << b
				}
			}
		}
	}
	return out
}

// port_now is the port as it is known now; see find_again.
fn (mut s Session) port_now() PortInfo {
	s.lock.lock()
	defer { s.lock.unlock() }
	return s.port
}

fn (mut s Session) set_settings(settings PortSettings) {
	s.lock.lock()
	s.settings = settings
	s.configured = false
	s.lock.unlock()
}

fn (mut s Session) connect() {
	s.lock.lock()
	if s.link == .disconnected {
		s.link = .connecting
		s.problem = ''
		s.vt.reset()
	}
	s.lock.unlock()
}

fn (mut s Session) disconnect() {
	s.lock.lock()
	s.link = .disconnected
	s.problem = ''
	s.outgoing = []u8{}
	s.lock.unlock()
}

fn (mut s Session) close() {
	s.lock.lock()
	s.closed = true
	s.lock.unlock()
}

// ports_changed tells the session which ports there are now. Not every driver reports an
// error when its device is unplugged.
fn (mut s Session) ports_changed(ports []PortInfo) {
	s.lock.lock()
	if s.port.usb {
		s.present = ports.any(it.path == s.port.path)
	}
	s.lock.unlock()
}
