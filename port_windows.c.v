module main

#include <windows.h>

fn C.GetCommState(handle voidptr, dcb voidptr) int
fn C.SetCommState(handle voidptr, dcb voidptr) int
fn C.SetCommTimeouts(handle voidptr, timeouts voidptr) int
fn C.SetupComm(handle voidptr, in_size u32, out_size u32) int

// Dcb mirrors the Win32 DCB; its bit fields are the one word `flags`.
struct Dcb {
mut:
	size      u32
	baud      u32
	flags     u32
	reserved  u16
	xon_lim   u16
	xoff_lim  u16
	byte_size u8
	parity    u8
	stop_bits u8
	xon       u8
	xoff      u8
	error     u8
	eof       u8
	event     u8
	reserved1 u16
}

struct CommTimeouts {
	read_interval         u32
	read_total_multiplier u32
	read_total            u32
	write_multiplier      u32
	write_total           u32
}

const dcb_binary = u32(1)
const dcb_parity = u32(1 << 1)
const dcb_out_cts = u32(1 << 2)
const dcb_dtr_on = u32(1 << 4)
const dcb_out_x = u32(1 << 8)
const dcb_in_x = u32(1 << 9)
const dcb_rts_on = u32(1 << 12)
const dcb_rts_handshake = u32(2 << 12)

const error_file_not_found = 2
const error_access_denied = 5

struct Port {
	handle voidptr
}

fn open_port(path string, settings PortSettings) !Port {
	// The prefix is needed for COM10 and up, and works for all.
	full := if path.starts_with('\\\\') { path } else { '\\\\.\\' + path }
	handle := C.CreateFileW(full.to_wide(), u32(C.GENERIC_READ) | u32(C.GENERIC_WRITE), 0, unsafe { nil }, u32(C.OPEN_EXISTING), 0, unsafe { nil })
	if handle == voidptr(-1) {
		code := int(C.GetLastError())
		return error(match code {
			error_access_denied { 'it is in use by another program' }
			error_file_not_found { 'it is not plugged in' }
			else { 'Windows error ${code}' }
		})
	}
	port := Port{
		handle: handle
	}
	port.configure(settings) or {
		port.close()
		return err
	}
	return port
}

fn (p Port) configure(settings PortSettings) ! {
	mut dcb := Dcb{}
	dcb.size = sizeof(Dcb)
	if C.GetCommState(p.handle, voidptr(&dcb)) == 0 {
		return error('it is not a serial port')
	}
	dcb.baud = u32(settings.baud)
	dcb.byte_size = u8(settings.data_bits)
	dcb.parity = match settings.parity {
		'O' { u8(1) }
		'E' { u8(2) }
		else { u8(0) }
	}
	dcb.stop_bits = if settings.stop_bits == 2 { u8(2) } else { u8(0) }
	// Many USB devices send nothing until DTR tells them that a terminal is there.
	dcb.flags = dcb_binary | dcb_dtr_on
	if settings.parity != 'N' {
		dcb.flags |= dcb_parity
	}
	match settings.flow {
		'rtscts' { dcb.flags |= dcb_out_cts | dcb_rts_handshake }
		'xonxoff' { dcb.flags |= dcb_out_x | dcb_in_x | dcb_rts_on }
		else { dcb.flags |= dcb_rts_on }
	}
	dcb.xon = 0x11
	dcb.xoff = 0x13
	C.SetupComm(p.handle, 65536, 65536)
	if C.SetCommState(p.handle, voidptr(&dcb)) == 0 {
		return error('it does not support these settings')
	}
	// A read returns as soon as there is anything, or after 10 ms with nothing. A write
	// gives up after a second when flow control holds it back.
	timeouts := CommTimeouts{
		read_interval:         0xffffffff
		read_total_multiplier: 0xffffffff
		read_total:            10
		write_total:           1000
	}
	if C.SetCommTimeouts(p.handle, voidptr(&timeouts)) == 0 {
		return error('it does not support timeouts')
	}
}

// read waits a moment for data and returns the number of bytes received, or an error when
// the port is gone.
fn (p Port) read(mut buf []u8) !int {
	mut got := u32(0)
	if !C.ReadFile(p.handle, buf.data, u32(buf.len), voidptr(&got), unsafe { nil }) {
		return error('the connection was lost')
	}
	return int(got)
}

// write sends data and returns how much of it was sent.
fn (p Port) write(data []u8) !int {
	mut sent := u32(0)
	if !C.WriteFile(p.handle, data.data, u32(data.len), voidptr(&sent), unsafe { nil }) {
		return error('the connection was lost')
	}
	return int(sent)
}

fn (p Port) close() {
	C.CloseHandle(p.handle)
}
