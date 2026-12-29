module main

import ui

fn test_arguments() {
	requests := parse_args(['COM5', '115200', 'COM7', '/dev/pts/300', '9600'])!
	assert requests.map(it.port.path) == ['COM5', 'COM7', '/dev/pts/300']
	assert requests.map(it.baud) == [115200, 0, 9600]
	assert requests[2].port.name == '300'
	assert parse_args([])!.len == 0
	for wrong in [['--help'], ['--what'], ['COM5', '0'], ['']] {
		parse_args(wrong) or { continue }
		assert false, wrong.str()
	}
}

fn test_keys() {
	assert key_bytes(.up, false).bytestr() == '\x1b[A'
	assert key_bytes(.up, true).bytestr() == '\x1bOA'
	assert key_bytes(.a, false).len == 0
	assert control_code(.c) or { 0 } == 3
	assert control_code(.left_bracket) or { 0 } == 27
	if _ := control_code(ui.KeyCode.f1) {
		assert false
	}
}

fn test_pasted_line_breaks_are_sent_as_enter() {
	assert paste_bytes('a\r\nb\nc\rd\t\x1b[A', '\r'.bytes()).bytestr() == 'a\rb\rc\rd\t[A'
	assert paste_bytes('a\nb', '\r\n'.bytes()).bytestr() == 'a\r\nb'
	assert paste_bytes('åäö', '\r'.bytes()).bytestr() == 'åäö'
}

fn test_echo() {
	assert echo_text('ls\r'.bytes()).bytestr() == 'ls\r\n'
	assert echo_text('ls\r\n'.bytes()).bytestr() == 'ls\r\n'
	assert echo_text('\x7f'.bytes()).bytestr() == '\x08 \x08'
	assert echo_text('\x1b[A'.bytes()).len == 0
	assert echo_text('ö'.bytes()).bytestr() == 'ö'
}
