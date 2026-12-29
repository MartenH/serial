module main

fn test_windows_ids() {
	vid, pid, serial, iface, ok := parse_windows_id(r'USB\VID_2341&PID_0043\55731323536351F0C1B1',
		r'USB\ROOT_HUB30\4&1')
	assert ok
	assert [vid, pid, serial, iface] == ['2341', '0043', '55731323536351F0C1B1', '']

	_, _, serial2, iface2, _ := parse_windows_id(r'USB\VID_303A&PID_1001&MI_00\7&2F1A&0&0000',
		r'USB\VID_303A&PID_1001\34:85:18:AC:00:11')
	assert serial2 == '34:85:18:AC:00:11'
	assert iface2 == '00'

	// No serial number: a CH340.
	vid3, _, serial3, _, _ := parse_windows_id(r'USB\VID_1A86&PID_7523\5&2C8A&0&3', '')
	assert vid3 == '1A86'
	assert serial3 == ''

	vid4, pid4, serial4, _, _ := parse_windows_id(r'FTDIBUS\VID_0403+PID_6001+A10K1234A\0000', '')
	assert [vid4, pid4, serial4] == ['0403', '6001', 'A10K1234A']

	_, _, _, _, usb := parse_windows_id(r'ACPI\PNP0501\1', '')
	assert !usb
}

fn test_order() {
	mut ports := ['COM10', 'COM1', 'COM9'].map(PortInfo{
		name: it
		usb:  it != 'COM1'
	})
	sort_ports(mut ports)
	assert ports.map(it.name) == ['COM9', 'COM10', 'COM1']
}

fn test_keys() {
	a := PortInfo{
		name:   'COM5'
		usb:    true
		vid:    '303A'
		pid:    '1001'
		serial: 'ABC'
	}
	moved := PortInfo{
		...a
		name: 'COM7'
	}
	assert a.key() == moved.key()
	no_serial := PortInfo{
		...a
		serial: ''
	}
	assert no_serial.key() != a.key()
	second := PortInfo{
		...a
		iface: '02'
	}
	assert second.key() != a.key()
}

fn test_list_ports_works_here() {
	for port in list_ports() {
		assert port.name != '' && port.path != ''
	}
}
