module main

import os
import time

// These tests talk to a pseudo terminal, which behaves like a serial port without a cable.

#include <pty.h>
#flag linux -lutil

fn C.openpty(master &i32, slave &i32, name &char, termios voidptr, winsize voidptr) i32
fn C.ttyname(fd i32) &char

struct Device {
	fd   i32
	path string
}

fn new_device() Device {
	mut master := i32(0)
	mut slave := i32(0)
	assert C.openpty(&master, &slave, unsafe { nil }, unsafe { nil }, unsafe { nil }) == 0
	path := unsafe { cstring_to_vstring(C.ttyname(slave)) }
	C.close(slave)
	return Device{master, path}
}

fn (d Device) says(text string) {
	assert C.write(d.fd, text.str, uint(text.len)) == text.len
}

fn (d Device) hears(len int) string {
	mut buf := []u8{len: 4096}
	mut out := []u8{}
	for out.len < len {
		n := int(C.read(d.fd, buf.data, uint(buf.len)))
		if n <= 0 {
			break
		}
		out << buf[..n]
	}
	return out.bytestr()
}

fn eventually(what string, check fn () bool) {
	for _ in 0 .. 300 {
		if check() {
			return
		}
		time.sleep(10 * time.millisecond)
	}
	assert false, what
}

fn (mut s Session) shown() string {
	s.lock.lock()
	defer { s.lock.unlock() }
	return s.vt.text(Pos{0, 0}, Pos{100, 0}).trim_space()
}

fn (mut s Session) link_now() Link {
	s.lock.lock()
	defer { s.lock.unlock() }
	return s.link
}

fn session(path string, settings PortSettings) &Session {
	return start_session(PortInfo{ path: path, name: os.base(path) }, settings, fn () {})
}

fn test_both_directions() {
	device := new_device()
	mut s := session(device.path, PortSettings{})
	eventually('connected', fn [mut s] () bool {
		return s.link_now() == .connected
	})
	device.says('hello\r\n\x1b[6n')
	eventually('text shown', fn [mut s] () bool {
		return s.shown() == 'hello'
	})
	assert device.hears(6) == '\x1b[2;1R'
	s.send('ls\r'.bytes())
	assert device.hears(3) == 'ls\r'
	assert s.shown() == 'hello' // no echo unless asked for

	mut settings := s.settings
	settings.echo = true
	settings.baud = 1234567
	s.set_settings(settings)
	s.send('hi\r'.bytes())
	assert device.hears(3) == 'hi\r'
	assert s.shown() == 'hello\nhi'

	big := 'x'.repeat(3000)
	s.send(big.bytes())
	assert device.hears(3000) == big
	s.close()
}

fn test_disconnect_and_connect() {
	device := new_device()
	mut s := session(device.path, PortSettings{})
	eventually('connected', fn [mut s] () bool {
		return s.link_now() == .connected
	})
	s.disconnect()
	time.sleep(100 * time.millisecond)
	assert s.link_now() == .disconnected
	s.send('lost'.bytes())
	s.connect()
	eventually('connected again', fn [mut s] () bool {
		return s.link_now() == .connected
	})
	s.send('a'.bytes())
	assert device.hears(1) == 'a'
	s.close()
}

fn test_unplugged_and_plugged_in_again() {
	link := os.join_path(os.temp_dir(), 'serial_terminal_port_${os.getpid()}')
	defer {
		os.rm(link) or {}
	}
	first := new_device()
	os.symlink(first.path, link)!
	mut s := session(link, PortSettings{})
	eventually('connected', fn [mut s] () bool {
		return s.link_now() == .connected
	})
	os.rm(link)!
	C.close(first.fd)
	eventually('noticed', fn [mut s] () bool {
		return s.link_now() == .waiting
	})
	second := new_device()
	os.symlink(second.path, link)!
	eventually('connected again', fn [mut s] () bool {
		return s.link_now() == .connected
	})
	second.says('back')
	eventually('text shown', fn [mut s] () bool {
		return s.shown() == 'back'
	})
	s.close()
}

fn test_problems_are_explained() {
	mut s := session('/dev/does-not-exist', PortSettings{})
	eventually('waiting', fn [mut s] () bool {
		return s.link_now() == .waiting
	})
	assert s.problem == 'it is not plugged in'
	s.close()
	open_port('/dev/null', PortSettings{}) or {
		assert err.msg() == 'it is not a serial port'
		return
	}
	assert false
}
