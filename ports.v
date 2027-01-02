module main

// ports.v describes a serial port of this computer. ports_linux.c.v and
// ports_windows.c.v find them.

struct PortInfo {
	path        string // what to open: COM5, /dev/ttyUSB0
	name        string // what to show: COM5, ttyUSB0
	description string // the product name, or the driver's name for the port
	usb         bool
	vid         string // the USB vendor and product id, four hex digits
	pid         string
	serial      string // the USB serial number, when the device has one
	iface       string // the USB interface, for devices with several ports
}

// key names the device rather than the port, so that its settings are found again when
// it comes back under another port name. Devices without a serial number cannot be told
// from another one of the same kind: for them, the port name is part of the key.
fn (p PortInfo) key() string {
	if !p.usb {
		return p.name
	}
	id := 'usb ${p.vid}:${p.pid}'
	which := if p.serial != '' { p.serial } else { p.name }
	return if p.iface == '' { '${id} ${which}' } else { '${id} ${which} #${p.iface}' }
}

// title is the port with the name of the device.
fn (p PortInfo) title() string {
	return if p.description == '' { p.name } else { '${p.name}  ${p.description}' }
}

// details is the second line in the list of ports.
fn (p PortInfo) details() string {
	if !p.usb {
		return 'Not a USB port'
	}
	mut text := 'USB ${p.vid}:${p.pid}'
	if p.serial != '' {
		text += '   serial number ${p.serial}'
	}
	return text
}

// ports_now finds devices among the ports there are now, where they may have another port
// name. A device that is not there keeps the port it had. Some devices of the same kind also
// have the same serial number: each is then the one with the port name it had, if it is there.
fn ports_now(devices []PortInfo, ports []PortInfo) []PortInfo {
	mut found := devices.clone()
	mut left := ports.clone()
	mut moved := []int{}
	for i, device in devices {
		at := left.map(it.path == device.path && it.key() == device.key()).index(true)
		if at >= 0 {
			found[i] = left[at]
			left.delete(at)
		} else {
			moved << i
		}
	}
	for i in moved {
		at := left.map(it.key()).index(devices[i].key())
		if at >= 0 {
			found[i] = left[at]
			left.delete(at)
		}
	}
	return found
}

// sort_ports puts the USB ports first and COM10 after COM9.
fn sort_ports(mut ports []PortInfo) {
	ports.sort_with_compare(fn (a &PortInfo, b &PortInfo) int {
		if a.usb != b.usb {
			return if a.usb { -1 } else { 1 }
		}
		a_prefix, a_number := split_number(a.name)
		b_prefix, b_number := split_number(b.name)
		if a_prefix != b_prefix {
			return if a_prefix < b_prefix { -1 } else { 1 }
		}
		return a_number - b_number
	})
}

fn split_number(name string) (string, int) {
	mut end := name.len
	for end > 0 && name[end - 1].is_digit() {
		end--
	}
	return name[..end], name[end..].int()
}

// parse_windows_id reads what Windows knows about a USB port out of its device instance
// id, such as `USB\VID_303A&PID_1001&MI_00\7&2F1A&0&0000`. The ports of a device with
// several interfaces have an id of their own; the serial number is in that of their
// parent, the whole device. ok is false for a port that is not a USB port.
fn parse_windows_id(id string, parent string) (string, string, string, string, bool) {
	upper := id.to_upper()
	vid := upper.all_after('VID_').limit(4)
	pid := upper.all_after('PID_').limit(4)
	if !upper.contains('VID_') || !upper.contains('PID_') {
		return '', '', '', '', false
	}
	// FTDI's driver: FTDIBUS\VID_0403+PID_6001+A10K1234A\0000
	if upper.starts_with('FTDIBUS') {
		parts := id.split('\\')
		fields := if parts.len > 1 { parts[1].split('+') } else { []string{} }
		return vid, pid, if fields.len > 2 { fields[2] } else { '' }, '', true
	}
	iface := if upper.contains('&MI_') { upper.all_after('&MI_').limit(2) } else { '' }
	device := if iface == '' { id } else { parent }
	instance := if device.contains('\\') { device.all_after_last('\\') } else { '' }
	// Windows makes up an id with `&` in it for a device without a serial number.
	serial := if instance.contains('&') { '' } else { instance }
	return vid, pid, serial, iface, true
}
