module main

import os

#include <poll.h>
#include <fcntl.h>
#include <sys/ioctl.h>

// Termios2 mirrors struct termios2 of the kernel (asm-generic/termbits.h). Unlike the C
// library's termios it takes any baud rate, not only the ones with a name.
struct Termios2 {
mut:
	iflag  u32
	oflag  u32
	cflag  u32
	lflag  u32
	line   u8
	cc     [19]u8
	ispeed u32
	ospeed u32
}

struct C.pollfd {
mut:
	fd      i32
	events  i16
	revents i16
}

fn C.poll(fds &C.pollfd, nfds u64, timeout i32) i32

const tcgets2 = u64(0x802c542a)
const tcsets2 = u64(0x402c542b)
const cflag_bother = u32(0x1000)
const cflag_cs5 = u32(0) // CS6, CS7 and CS8 follow in steps of 0x10
const cflag_cstopb = u32(0x40)
const cflag_cread = u32(0x80)
const cflag_parenb = u32(0x100)
const cflag_parodd = u32(0x200)
const cflag_hupcl = u32(0x400)
const cflag_clocal = u32(0x800)
const cflag_crtscts = u32(0x80000000)
const iflag_ignbrk = u32(1)
const iflag_ixon = u32(0x400)
const iflag_ixoff = u32(0x1000)

struct Port {
	fd int
}

fn open_port(path string, settings PortSettings) !Port {
	fd := C.open(&char(path.str), C.O_RDWR | C.O_NOCTTY | C.O_NONBLOCK | C.O_CLOEXEC)
	if fd < 0 {
		code := C.errno
		return error(match code {
			C.EACCES { 'no permission to open it (is your user in the dialout group?)' }
			C.EBUSY { 'it is in use by another program' }
			C.ENOENT, C.ENODEV, C.ENXIO { 'it is not plugged in' }
			else { os.get_error_msg(code) }
		})
	}
	port := Port{
		fd: int(fd)
	}
	port.configure(settings) or {
		port.close()
		return err
	}
	// Two programs reading one port would each get half of the text.
	C.ioctl(fd, u64(C.TIOCEXCL), unsafe { nil })
	return port
}

fn (p Port) configure(settings PortSettings) ! {
	mut t := Termios2{}
	if C.ioctl(p.fd, tcgets2, voidptr(&t)) != 0 {
		return error('it is not a serial port')
	}
	t.iflag = iflag_ignbrk
	t.oflag = 0
	t.lflag = 0
	t.cflag = cflag_bother | cflag_cread | cflag_clocal | cflag_hupcl
	t.cflag |= cflag_cs5 + u32(settings.data_bits - 5) * 0x10
	if settings.stop_bits == 2 {
		t.cflag |= cflag_cstopb
	}
	match settings.parity {
		'E' { t.cflag |= cflag_parenb }
		'O' { t.cflag |= cflag_parenb | cflag_parodd }
		else {}
	}
	match settings.flow {
		'rtscts' { t.cflag |= cflag_crtscts }
		'xonxoff' { t.iflag |= iflag_ixon | iflag_ixoff }
		else {}
	}
	t.ispeed = u32(settings.baud)
	t.ospeed = u32(settings.baud)
	t.cc[C.VMIN] = 0
	t.cc[C.VTIME] = 0
	if C.ioctl(p.fd, tcsets2, voidptr(&t)) != 0 {
		return error('it does not support these settings: ${os.get_error_msg(C.errno)}')
	}
}

// read waits a moment for data and returns the number of bytes received, or an error when
// the port is gone.
fn (p Port) read(mut buf []u8) !int {
	mut fds := C.pollfd{
		fd:     p.fd
		events: i16(C.POLLIN)
	}
	ready := C.poll(&fds, 1, 10)
	if ready <= 0 {
		return 0
	}
	n := int(C.read(p.fd, buf.data, uint(buf.len)))
	if n > 0 {
		return n
	}
	if n < 0 && (C.errno == C.EAGAIN || C.errno == C.EINTR) {
		return 0
	}
	return error('the connection was lost')
}

// write sends what the port has room for and returns how much that was.
fn (p Port) write(data []u8) !int {
	n := int(C.write(p.fd, data.data, uint(data.len)))
	if n >= 0 {
		return n
	}
	if C.errno == C.EAGAIN || C.errno == C.EINTR {
		return 0
	}
	return error('the connection was lost')
}

fn (p Port) close() {
	// The port stays locked while anything else has it open, also for this program.
	C.ioctl(p.fd, u64(C.TIOCNXCL), unsafe { nil })
	C.close(p.fd)
}
