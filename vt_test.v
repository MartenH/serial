module main

fn screen(cols int, rows int, data string) Vt {
	mut t := new_vt(cols, rows)
	t.feed(data.bytes())
	return t
}

fn (t &Vt) all() []string {
	mut out := []string{}
	for line in t.lines {
		out << line.cells.map(it.ch).string().trim_right(' ')
	}
	for out.len > 0 && out.last() == '' {
		out.pop()
	}
	return out
}

fn test_lines_and_line_ends() {
	assert screen(20, 5, 'one\r\ntwo').all() == ['one', 'two']
	assert screen(20, 5, 'one\ntwo').all() == ['one', 'two']
	assert screen(20, 5, 'progress 10%\rprogress 99%').all() == ['progress 99%']
	assert screen(20, 5, 'ab\tc').all() == ['ab      c']
	assert screen(20, 5, 'abc\x08\x08X').all() == ['aXc']
}

fn test_bare_line_feed_in_full_screen_programs_keeps_the_column() {
	assert screen(20, 5, '\x1b[?1hone\ntwo').all() == ['one', '   two']
}

fn test_history() {
	mut t := screen(20, 3, '1\n2\n3\n4\n5')
	assert t.all() == ['1', '2', '3', '4', '5']
	assert t.base == 2
	assert t.total() == 5
	t.feed('\x1b[Htop'.bytes())
	assert t.all() == ['1', '2', 'top', '4', '5']
}

fn test_history_is_bounded_and_positions_stay_valid() {
	mut t := new_vt(20, 3)
	for i in 0 .. 2 * max_history + history_slack {
		t.feed('line ${i}\n'.bytes())
	}
	assert t.lines.len <= max_history + history_slack + 3
	assert t.dropped > 0
	last := 2 * max_history + history_slack - 1
	assert t.text(Pos{last, 0}, Pos{last, 20}) == 'line ${last}'
	t.clear()
	assert t.total() == 1
}

fn test_wrap() {
	mut t := screen(5, 4, 'abcdefg\r\nx')
	assert t.all() == ['abcde', 'fg', 'x']
	assert t.text(Pos{0, 0}, Pos{2, 1}) == 'abcdefg\nx'
	// A line exactly as wide as the window does not leave an empty line behind.
	assert screen(5, 4, 'abcde\r\nx').all() == ['abcde', 'x']
	assert screen(5, 4, '\x1b[?7labcdefg').all() == ['abcdg']
}

fn test_utf8() {
	assert screen(20, 3, 'åäö → 20 °C').all() == ['åäö → 20 °C']
	mut t := new_vt(20, 3)
	// Noise from a wrong baud rate, then text.
	t.feed([u8(0xff), 0xc3, `a`, 0x80, 0xe2, 0x82, `b`])
	assert t.all() == ['\ufffd\ufffda\ufffd\ufffdb']
}

fn test_shell_line_editing() {
	// What Zephyr's and most other shells send: colors, cursor moves, erasing.
	assert screen(40, 5, '\x1b[1;32muart:~\$ \x1b[mhelp\x1b[2Dxx\x1b[K').all() == ['uart:~\$ hexx']
	assert screen(40, 5, 'abcdef\x1b[4D\x1b[2P').all() == ['abef']
	assert screen(40, 5, 'abef\x1b[2D\x1b[2@cd').all() == ['abcdef']
	assert screen(40, 5, 'one\r\ntwo\x1b[2J\x1b[Hnew').all() == ['new']
}

fn test_styles() {
	mut t := screen(40, 3, '\x1b[1;31mE\x1b[0m\x1b[38;5;196mx\x1b[48;2;1;2;3my\x1b[7;39;49mz')
	cells := t.lines[0].cells
	assert cells[0].style.bold && cells[0].style.fg == numbered | 1
	assert cells[1].style.fg == 0xff0000 && !cells[1].style.bold
	assert cells[2].style.bg == 0x010203
	assert cells[3].style.inverse && cells[3].style.fg == default_color
	// Truncated and unknown sequences are harmless.
	t.feed('\x1b[38m\x1b[48;5m\x1b[999m\x1b[>4;2m\x1b[?999hok'.bytes())
	assert t.all() == ['Exyzok']
}

fn test_replies() {
	mut t := screen(80, 24, 'ab\x1b[6n')
	assert t.reply.bytestr() == '\x1b[1;3R'
	t.reply = []u8{}
	// How shells find out the width of the terminal.
	t.feed('\x1b[999C\x1b[6n\x1b[5n\x1b[c'.bytes())
	assert t.reply.bytestr() == '\x1b[1;80R\x1b[0n\x1b[?1;2c'
}

fn test_scroll_region() {
	mut t := screen(10, 5, 'a\nb\nc\nd\ne\x1b[2;4r\x1b[4;1H\nX')
	assert t.all() == ['a', 'c', 'd', 'X', 'e']
	assert t.base == 0
	t.feed('\x1b[2;1H\x1bM'.bytes())
	assert t.all() == ['a', '', 'c', 'd', 'e']
	assert screen(10, 5, 'a\nb\nc\nd\x1b[2;1H\x1b[L').all() == ['a', '', 'b', 'c', 'd']
	assert screen(10, 5, 'a\nb\nc\nd\x1b[2;1H\x1b[M').all() == ['a', 'c', 'd']
	// Deleting the first line of the screen deletes it, it does not become history.
	assert screen(10, 2, 'a\nb\x1b[H\x1b[M').all() == ['b']
}

fn test_alternate_screen() {
	mut t := screen(10, 3, '1\n2\n3\n4\x1b[?1049h\x1b[2J\x1b[Heditor')
	assert t.all() == ['1', 'editor']
	t.feed('\x1b[?1049l!'.bytes())
	assert t.all() == ['1', '2', '3', '4!']
}

fn test_strings_are_skipped() {
	assert screen(20, 3, 'a\x1b]0;title\x07b\x1b]0;t\x1b\\c\x1bPq#0\x1b\\d').all() == ['abcd']
	assert screen(20, 3, '\x1b(0lqk\x1b(Bq').all() == ['┌─┐q']
}

fn test_resize() {
	mut t := screen(20, 5, '1\n2\n3\n4\n5')
	t.resize(20, 3)
	assert t.base == 2 && t.cur.y == 2
	t.feed('!'.bytes())
	assert t.all() == ['1', '2', '3', '4', '5!']
	t.resize(20, 10)
	assert t.base == 0 && t.cur.y == 4
	t.feed('?'.bytes())
	assert t.all() == ['1', '2', '3', '4', '5!?']
	// A screen that is not full yet stays where it is.
	mut small := screen(20, 5, 'prompt>')
	small.resize(20, 3)
	assert small.base == 0 && small.cur.y == 0
}

fn test_copy() {
	t := screen(20, 3, 'hello world   \r\nsecond')
	assert t.text(Pos{0, 6}, Pos{1, 3}) == 'world\nsec'
	assert t.text(Pos{1, 3}, Pos{0, 6}) == 'world\nsec'
	from, to := t.word_at(Pos{0, 7})
	assert t.text(from, to) == 'world'
}

fn test_random_bytes_never_panic() {
	mut seed := u32(12345)
	mut t := new_vt(30, 8)
	alphabet := '\x1b[[;?0123456789hlmrHJKLMPST@XABCDEFGdsu78cMD\n\r\t\x08 aåb(0]\x07'.bytes()
	for i in 0 .. 200_000 {
		seed = seed * 1103515245 + 12345
		r := int((seed >> 16) & 0x7fff)
		t.feed_byte(if r % 16 == 0 { u8(r >> 4) } else { alphabet[r % alphabet.len] })
		if i % 1000 == 0 {
			t.resize(1 + r % 60, 1 + (r >> 6) % 20)
		}
		assert t.cur.x >= 0 && t.cur.x < t.cols && t.cur.y >= 0 && t.cur.y < t.rows
	}
}
