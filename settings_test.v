module main

import os

const test_dir = os.join_path(os.temp_dir(), 'serial_terminal_test_${os.getpid()}')
const test_file = os.join_path(test_dir, 'sub', 'settings.json')

fn testsuite_end() {
	os.rmdir_all(test_dir) or {}
}

fn test_round_trip() {
	assert load_config(test_file).settings_for('COM5') == PortSettings{}
	mut mine := PortSettings{
		baud:  921600
		flow:  'rtscts'
		enter: 'crlf'
		echo:  true
	}
	mine.set_frame('7E2')
	assert mine.frame() == '8N1' // not one of the choices
	mine.set_frame('7E1')
	assert mine.frame() == '7E1'
	remember_port(test_file, 'usb 303A:1001 ABC', mine)!
	remember_port(test_file, 'COM1', PortSettings{ baud: 9600 })!
	remember_port(test_file, 'COM1', PortSettings{ baud: 19200 })!
	config := load_config(test_file)
	assert config.settings_for('usb 303A:1001 ABC') == mine
	assert config.settings_for('COM1').baud == 19200
	assert config.settings_for('never seen').baud == 19200
	assert config.ports.len == 2
	assert os.ls(os.dir(test_file))! == ['settings.json']
}

fn test_hand_edited_file() {
	os.mkdir_all(os.dir(test_file))!
	os.write_file(test_file, '{"ports": {"COM3": {"baud": -5, "parity": "X", "flow": "rtscts"}}, "width": 3}')!
	config := load_config(test_file)
	assert config.settings_for('COM3') == PortSettings{
		flow: 'rtscts'
	}
	assert config.width == min_width
	assert config.theme == 'mixed' && config.font_size == 14
	os.write_file(test_file, '{"theme": "pink", "font_size": 500}')!
	assert load_config(test_file).theme == 'mixed'
	assert load_config(test_file).font_size == max_font
	remember_look(test_file, 'dark', 11)!
	assert load_config(test_file).theme == 'dark'
	assert load_config(test_file).font_size == 11
	os.write_file(test_file, 'not json')!
	assert load_config(test_file) == Config{}
	assert os.read_file(test_file + '.broken')! == 'not json'
}

fn test_panes() {
	usb := PortInfo{
		path:   'COM6'
		name:   'COM6'
		usb:    true
		vid:    '10C4'
		pid:    'EA60'
		serial: '0001'
	}
	other := PortInfo{
		path: 'COM1'
		name: 'COM1'
	}
	panes := [SavedPane{ ports: [other, usb], active: 1, share: 2 }, SavedPane{
		ports: [PortInfo{ path: 'COM7', name: 'COM7' }]
	}]
	remember_panes(test_file, panes, 1)!
	remember_port(test_file, 'COM1', PortSettings{ baud: 9600 })!
	config := load_config(test_file)
	assert config.panes == panes
	assert config.focus == 1
	assert config.panes[0].ports[1].key() == usb.key()
	os.write_file(test_file, '{"focus": 7, "panes": [{"ports": []}, {"active": 5, "share": -1, "ports": [{"path": "COM3", "name": "COM3"}, {}]}]}')!
	edited := load_config(test_file)
	assert edited.focus == 0
	assert edited.panes == [SavedPane{ ports: [PortInfo{ path: 'COM3', name: 'COM3' }] }]
}

fn test_unusual_settings() {
	mut settings := PortSettings{
		baud: 9600
	}
	assert settings.unusual() == []
	settings.set_frame('7E1')
	settings.flow = 'rtscts'
	settings.enter = 'lf'
	settings.echo = true
	assert settings.unusual() == ['7E1', 'RTS/CTS', 'Enter: LF', 'Echo']
}
