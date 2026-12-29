module main

import os

// list_ports finds the serial ports in sysfs. Every real port has a `device` there, which
// the many virtual consoles have not; for a USB port one of the directories above it is
// the USB device, with the ids and names it reported.
fn list_ports() []PortInfo {
	mut ports := []PortInfo{}
	for name in os.ls('/sys/class/tty') or { []string{} } {
		dir := '/sys/class/tty/${name}'
		if !os.exists('${dir}/device') || !os.exists('/dev/${name}') {
			continue
		}
		// The kernel makes ttyS devices for ports that may not exist; type 0 is "none".
		if name.starts_with('ttyS') && read_attribute('${dir}/type') == '0' {
			continue
		}
		mut up := os.real_path('${dir}/device')
		mut iface := ''
		for up.len > '/sys/devices'.len && !os.exists('${up}/idVendor') {
			if iface == '' {
				iface = read_attribute('${up}/bInterfaceNumber')
			}
			up = os.dir(up)
		}
		if !os.exists('${up}/idVendor') {
			ports << PortInfo{
				path: '/dev/${name}'
				name: name
			}
			continue
		}
		product := read_attribute('${up}/product')
		vendor := read_attribute('${up}/manufacturer')
		ports << PortInfo{
			path:        '/dev/${name}'
			name:        name
			description: if product != '' { product } else { vendor }
			usb:         true
			vid:         read_attribute('${up}/idVendor').to_upper()
			pid:         read_attribute('${up}/idProduct').to_upper()
			serial:      read_attribute('${up}/serial')
			// Only worth telling apart when there is more than one.
			iface:       if read_attribute('${up}/bNumInterfaces').int() > 2 { iface } else { '' }
		}
	}
	sort_ports(mut ports)
	return ports
}

fn read_attribute(path string) string {
	return (os.read_file(path) or { '' }).trim_space()
}
