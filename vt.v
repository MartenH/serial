module main

// vt.v is the terminal itself: it turns the bytes a device sends into lines of styled
// cells. It knows the VT100/xterm sequences that shells, boot loaders and full-screen
// programs use on a serial line, and nothing about ports or windows.

const default_color = u32(0xffff_ffff)
const max_history = 10_000
// The history is trimmed in steps of this many lines, so that the cost of moving the
// remaining lines is paid once per step rather than once per line.
const history_slack = 1000

const palette = [u32(0x4b5261), 0xe5616b, 0x8fc379, 0xe2b86b, 0x5fa8f0, 0xc77ddb, 0x54b7c2, 0xc9ced8,
	0x6b7280, 0xff7b86, 0xa9dc93, 0xf5cf86, 0x7fbcff, 0xdb97ee, 0x71d0db, 0xffffff]!

struct Style {
mut:
	fg        u32 = default_color
	bg        u32 = default_color
	bold      bool
	dim       bool
	underline bool
	inverse   bool
}

struct Cell {
mut:
	ch    rune = ` `
	style Style
}

struct Line {
mut:
	cells []Cell
	// wrapped is true when the text runs on into the next line, because it was longer
	// than the window is wide. Copied text has no line break there.
	wrapped bool
}

// Pos is a place in the text. line counts from the first line ever received, so it still
// names the same text after old lines were dropped from the history.
struct Pos {
	line int
	col  int
}

fn (a Pos) before(b Pos) bool {
	return a.line < b.line || (a.line == b.line && a.col < b.col)
}

enum VtState {
	ground
	escape
	csi
	text_string // OSC, DCS, ...: skipped up to its terminator
	string_escape
	charset
	skip_one
}

struct Cursor {
mut:
	x     int
	y     int
	style Style
}

struct Vt {
mut:
	cols int = 80
	rows int = 24
	// lines holds the history followed by the screen, which starts at lines[base].
	// Lines at the end may be missing: they are empty.
	lines   []Line
	base    int
	dropped int // lines removed from the front of the history so far
	cur     Cursor
	saved   Cursor
	top     int // the scroll region, both ends included
	bottom  int = 23
	// The cursor stays on the last column until the next character arrives.
	wrap_pending   bool
	autowrap       bool = true
	cursor_visible bool = true
	app_cursor     bool
	paste_brackets bool
	line_drawing   bool
	alt_active     bool
	main_screen    []Line
	main_cursor    Cursor
	reply          []u8 // what the device asked for (cursor position, terminal type)
	last_ch        rune = ` `
	state          VtState
	params         []int
	param_open     bool
	prefix         u8
	intermediate   u8
	utf8_need      int
	utf8_value     u32
	utf8_min       u32
}

fn new_vt(cols int, rows int) Vt {
	return Vt{
		cols:   cols
		rows:   rows
		bottom: rows - 1
	}
}

// total is the number of lines there are to scroll through.
fn (t &Vt) total() int {
	mut n := t.base + t.cur.y + 1
	if t.lines.len > n {
		n = t.lines.len
	}
	return if n > t.base + t.rows { t.base + t.rows } else { n }
}

// clear forgets everything received so far, on the screen and in the history.
fn (mut t Vt) clear() {
	t.dropped += t.lines.len
	t.lines = []Line{}
	t.base = 0
	t.cur = Cursor{}
	t.wrap_pending = false
}

// reset puts the terminal in its initial state and keeps the text.
fn (mut t Vt) reset() {
	if t.alt_active {
		t.set_alt_screen(false)
	}
	t.cur.style = Style{}
	t.top = 0
	t.bottom = t.rows - 1
	t.autowrap = true
	t.cursor_visible = true
	t.app_cursor = false
	t.paste_brackets = false
	t.line_drawing = false
	t.wrap_pending = false
	t.state = .ground
	t.utf8_need = 0
}

fn (mut t Vt) resize(cols int, rows int) {
	if cols == t.cols && rows == t.rows {
		return
	}
	// Empty lines below the cursor are not worth pushing text into the history for.
	for t.lines.len > t.base + t.cur.y + 1 && t.lines.last().cells.len == 0 {
		t.lines.pop()
	}
	line := t.base + t.cur.y
	last := if t.lines.len > line + 1 { t.lines.len } else { line + 1 }
	if !t.alt_active {
		// A lower window hides lines at the top, a higher one shows them again.
		t.base = imax(imax(t.base - imax(rows - t.rows, 0), last - rows), 0)
	}
	t.cols = cols
	t.rows = rows
	t.cur.y = iclamp(line - t.base, 0, rows - 1)
	t.cur.x = imin(t.cur.x, cols - 1)
	t.top = 0
	t.bottom = rows - 1
	t.wrap_pending = false
}

fn (mut t Vt) feed(data []u8) {
	for b in data {
		t.feed_byte(b)
	}
}

fn (mut t Vt) feed_byte(b u8) {
	match t.state {
		.ground {
			t.ground(b)
		}
		.escape {
			t.escape(b)
		}
		.csi {
			t.csi_byte(b)
		}
		.text_string {
			if b == 0x1b {
				t.state = .string_escape
			} else if b == 0x07 || b == 0x18 || b == 0x1a {
				t.state = .ground
			}
		}
		.string_escape {
			t.state = .ground
			if b != `\\` {
				t.escape(b)
			}
		}
		.charset {
			t.line_drawing = b == `0`
			t.state = .ground
		}
		.skip_one {
			t.state = .ground
		}
	}
}

fn (mut t Vt) ground(b u8) {
	if t.utf8_need > 0 {
		if b & 0xc0 == 0x80 {
			t.utf8_value = (t.utf8_value << 6) | u32(b & 0x3f)
			t.utf8_need--
			if t.utf8_need == 0 {
				v := t.utf8_value
				valid := v >= t.utf8_min && v <= 0x10ffff && (v < 0xd800 || v > 0xdfff)
				t.put(if valid { rune(v) } else { `\ufffd` })
			}
			return
		}
		t.utf8_need = 0
		t.put(`\ufffd`)
	}
	if b < 0x20 {
		t.control(b)
	} else if b < 0x7f {
		if t.line_drawing && b >= 0x60 {
			t.put(line_drawing_rune(b))
		} else {
			t.put(rune(b))
		}
	} else if b >= 0xc2 && b <= 0xdf {
		t.utf8_start(1, u32(b & 0x1f), 0x80)
	} else if b >= 0xe0 && b <= 0xef {
		t.utf8_start(2, u32(b & 0x0f), 0x800)
	} else if b >= 0xf0 && b <= 0xf4 {
		t.utf8_start(3, u32(b & 0x07), 0x10000)
	} else if b != 0x7f {
		t.put(`\ufffd`)
	}
}

fn (mut t Vt) utf8_start(need int, value u32, min u32) {
	t.utf8_need = need
	t.utf8_value = value
	t.utf8_min = min
}

fn (mut t Vt) control(b u8) {
	match b {
		0x08 {
			t.cur.x = imax(t.cur.x - 1, 0)
			t.wrap_pending = false
		}
		0x09 {
			t.cur.x = imin((t.cur.x / 8 + 1) * 8, t.cols - 1)
		}
		0x0a, 0x0b, 0x0c {
			// Firmware often ends its lines with a bare line feed, which would print
			// a staircase. Full-screen programs do mean "one line down" by it, and
			// they are recognised by the modes they switch on.
			if !t.alt_active && !t.app_cursor {
				t.cur.x = 0
			}
			t.line_feed()
		}
		0x0d {
			t.cur.x = 0
			t.wrap_pending = false
		}
		0x1b {
			t.state = .escape
		}
		else {}
	}
}

fn (mut t Vt) line_feed() {
	t.wrap_pending = false
	if t.cur.y == t.bottom {
		t.scroll_up(t.top, 1)
	} else if t.cur.y < t.rows - 1 {
		t.cur.y++
	}
}

// ensure_line makes the screen line y exist and returns its index in lines.
fn (mut t Vt) ensure_line(y int) int {
	index := t.base + y
	for t.lines.len <= index {
		t.lines << Line{}
	}
	return index
}

fn (mut t Vt) put(ch rune) {
	if t.wrap_pending && t.autowrap {
		index := t.ensure_line(t.cur.y)
		t.lines[index].wrapped = true
		t.cur.x = 0
		t.line_feed()
	}
	index := t.ensure_line(t.cur.y)
	for t.lines[index].cells.len <= t.cur.x {
		t.lines[index].cells << Cell{}
	}
	t.lines[index].cells[t.cur.x] = Cell{
		ch:    ch
		style: t.cur.style
	}
	t.last_ch = ch
	if t.cur.x >= t.cols - 1 {
		t.wrap_pending = true
	} else {
		t.cur.x++
	}
}

// scroll_up moves the lines from `top` to the end of the scroll region up. Lines that
// leave the top of the whole screen go to the history.
fn (mut t Vt) scroll_up(top int, count int) {
	n := imin(count, t.bottom - top + 1)
	if top == 0 && t.bottom == t.rows - 1 && !t.alt_active {
		t.ensure_line(t.rows - 1)
		t.base += n
		if t.base > max_history + history_slack {
			drop := t.base - max_history
			t.lines.delete_many(0, drop)
			t.base -= drop
			t.dropped += drop
		}
		return
	}
	t.ensure_line(t.bottom)
	for _ in 0 .. n {
		t.lines.delete(t.base + top)
		t.lines.insert(t.base + t.bottom, Line{})
	}
}

fn (mut t Vt) scroll_down(top int, count int) {
	t.ensure_line(t.bottom)
	for _ in 0 .. imin(count, t.bottom - top + 1) {
		t.lines.delete(t.base + t.bottom)
		t.lines.insert(t.base + top, Line{})
	}
}

fn (mut t Vt) escape(b u8) {
	t.state = .ground
	match b {
		`[` {
			t.state = .csi
			t.params = []int{}
			t.param_open = false
			t.prefix = 0
			t.intermediate = 0
		}
		`]`, `P`, `X`, `^`, `_` {
			t.state = .text_string
		}
		`(` {
			t.state = .charset
		}
		`)`, `*`, `+`, `#`, `%`, ` ` {
			t.state = .skip_one
		}
		`7` {
			t.saved = t.cur
		}
		`8` {
			t.restore_cursor()
		}
		`D` {
			t.line_feed()
		}
		`E` {
			t.cur.x = 0
			t.line_feed()
		}
		`M` {
			t.wrap_pending = false
			if t.cur.y == t.top {
				t.scroll_down(t.top, 1)
			} else if t.cur.y > 0 {
				t.cur.y--
			}
		}
		`c` {
			t.reset()
			t.erase_display(2)
			t.cur = Cursor{}
		}
		0x1b {
			t.state = .escape
		}
		else {}
	}
}

fn (mut t Vt) restore_cursor() {
	t.cur = t.saved
	t.cur.x = imin(t.cur.x, t.cols - 1)
	t.cur.y = imin(t.cur.y, t.rows - 1)
	t.wrap_pending = false
}

fn (mut t Vt) csi_byte(b u8) {
	match b {
		`0`...`9` {
			if !t.param_open {
				t.params << 0
				t.param_open = true
			}
			if t.params.last() < 100_000 {
				t.params[t.params.len - 1] = t.params.last() * 10 + int(b - `0`)
			}
		}
		`;`, `:` {
			if !t.param_open {
				t.params << 0
			}
			t.param_open = false
			if t.params.len > 64 {
				t.state = .ground
			}
		}
		`<`...`?` {
			t.prefix = b
		}
		0x20...0x2f {
			t.intermediate = b
		}
		0x40...0x7e {
			t.state = .ground
			t.csi(b)
		}
		0x1b {
			t.state = .escape
		}
		0x18, 0x1a {
			t.state = .ground
		}
		else {
			// Control characters act even inside a sequence.
			if b < 0x20 {
				t.control(b)
			}
		}
	}
}

// param returns parameter i, or fallback when it is missing or zero.
fn (t &Vt) param(i int, fallback int) int {
	if i < t.params.len && t.params[i] > 0 {
		return t.params[i]
	}
	return fallback
}

fn (mut t Vt) move_to(x int, y int) {
	t.cur.x = iclamp(x, 0, t.cols - 1)
	t.cur.y = iclamp(y, 0, t.rows - 1)
	t.wrap_pending = false
}

fn (mut t Vt) csi(final u8) {
	if t.intermediate != 0 {
		return
	}
	if t.prefix != 0 {
		if t.prefix == `?` && (final == `h` || final == `l`) {
			for mode in t.params {
				t.private_mode(mode, final == `h`)
			}
		}
		return
	}
	n := t.param(0, 1)
	match final {
		`A` {
			limit := if t.cur.y >= t.top { t.top } else { 0 }
			t.move_to(t.cur.x, imax(t.cur.y - n, limit))
		}
		`B`, `e` {
			limit := if t.cur.y <= t.bottom { t.bottom } else { t.rows - 1 }
			t.move_to(t.cur.x, imin(t.cur.y + n, limit))
		}
		`C`, `a` {
			t.move_to(t.cur.x + n, t.cur.y)
		}
		`D` {
			t.move_to(t.cur.x - n, t.cur.y)
		}
		`E` {
			t.move_to(0, t.cur.y + n)
		}
		`F` {
			t.move_to(0, t.cur.y - n)
		}
		`G`, `\`` {
			t.move_to(n - 1, t.cur.y)
		}
		`d` {
			t.move_to(t.cur.x, n - 1)
		}
		`H`, `f` {
			t.move_to(t.param(1, 1) - 1, n - 1)
		}
		`J` {
			t.erase_display(t.param(0, 0))
		}
		`K` {
			t.erase_line(t.param(0, 0))
		}
		`X` {
			t.blank(t.cur.y, t.cur.x, t.cur.x + n)
		}
		`@` {
			index := t.ensure_line(t.cur.y)
			if t.cur.x < t.lines[index].cells.len {
				t.lines[index].cells.insert(t.cur.x, []Cell{len: imin(n, t.cols)})
				if t.lines[index].cells.len > t.cols {
					t.lines[index].cells.trim(t.cols)
				}
			}
		}
		`P` {
			index := t.ensure_line(t.cur.y)
			have := t.lines[index].cells.len - t.cur.x
			if have > 0 {
				t.lines[index].cells.delete_many(t.cur.x, imin(n, have))
			}
		}
		`L` {
			if t.cur.y >= t.top && t.cur.y <= t.bottom {
				t.scroll_down(t.cur.y, n)
			}
		}
		`M` {
			if t.cur.y >= t.top && t.cur.y <= t.bottom {
				t.delete_lines(n)
			}
		}
		`S` {
			t.scroll_up(t.top, n)
		}
		`T` {
			t.scroll_down(t.top, n)
		}
		`b` {
			for _ in 0 .. imin(n, t.cols) {
				t.put(t.last_ch)
			}
		}
		`m` {
			t.set_style()
		}
		`r` {
			top := t.param(0, 1) - 1
			bottom := imin(t.param(1, t.rows), t.rows) - 1
			if top < bottom {
				t.top = top
				t.bottom = bottom
				t.move_to(0, 0)
			}
		}
		`s` {
			t.saved = t.cur
		}
		`u` {
			t.restore_cursor()
		}
		`n` {
			if t.param(0, 0) == 5 {
				t.reply << '\x1b[0n'.bytes()
			} else if t.param(0, 0) == 6 {
				t.reply << '\x1b[${t.cur.y + 1};${t.cur.x + 1}R'.bytes()
			}
		}
		`c` {
			t.reply << '\x1b[?1;2c'.bytes()
		}
		else {}
	}
}

// delete_lines removes lines at the cursor. They are gone, not history.
fn (mut t Vt) delete_lines(count int) {
	t.ensure_line(t.bottom)
	for _ in 0 .. imin(count, t.bottom - t.cur.y + 1) {
		t.lines.delete(t.base + t.cur.y)
		t.lines.insert(t.base + t.bottom, Line{})
	}
}

fn (mut t Vt) private_mode(mode int, on bool) {
	match mode {
		1 { t.app_cursor = on }
		7 { t.autowrap = on }
		25 { t.cursor_visible = on }
		47, 1047, 1049 { t.set_alt_screen(on) }
		2004 { t.paste_brackets = on }
		else {}
	}
}

// set_alt_screen switches to the second screen of full-screen programs, which leaves the
// text as it was when they end.
fn (mut t Vt) set_alt_screen(on bool) {
	if on == t.alt_active {
		return
	}
	if on {
		t.main_cursor = t.cur
		t.main_screen = if t.lines.len > t.base { t.lines[t.base..].clone() } else { []Line{} }
		t.lines.trim(t.base)
		t.alt_active = true
	} else {
		t.lines.trim(t.base)
		t.lines << t.main_screen
		t.main_screen = []Line{}
		t.alt_active = false
		t.cur = t.main_cursor
		t.cur.x = imin(t.cur.x, t.cols - 1)
		// The window may have become lower meanwhile.
		over := t.cur.y - (t.rows - 1)
		if over > 0 {
			t.base += over
			t.cur.y -= over
		}
	}
	t.top = 0
	t.bottom = t.rows - 1
	t.wrap_pending = false
}

// blank erases the cells from..to of a screen line.
fn (mut t Vt) blank(y int, from int, to int) {
	index := t.ensure_line(y)
	end := imin(to, t.cols)
	if t.cur.style.bg == default_color && end >= t.lines[index].cells.len {
		if from < t.lines[index].cells.len {
			t.lines[index].cells.trim(from)
		}
		return
	}
	for t.lines[index].cells.len < end {
		t.lines[index].cells << Cell{}
	}
	for x in from .. end {
		t.lines[index].cells[x] = Cell{
			style: Style{
				bg: t.cur.style.bg
			}
		}
	}
}

fn (mut t Vt) erase_line(mode int) {
	match mode {
		0 { t.blank(t.cur.y, t.cur.x, t.cols) }
		1 { t.blank(t.cur.y, 0, t.cur.x + 1) }
		2 { t.blank(t.cur.y, 0, t.cols) }
		else {}
	}
	t.wrap_pending = false
}

fn (mut t Vt) erase_display(mode int) {
	match mode {
		0 {
			t.erase_line(0)
			for y in t.cur.y + 1 .. t.rows {
				t.blank(y, 0, t.cols)
			}
		}
		1 {
			for y in 0 .. t.cur.y {
				t.blank(y, 0, t.cols)
			}
			t.erase_line(1)
		}
		2 {
			for y in 0 .. t.rows {
				t.blank(y, 0, t.cols)
			}
		}
		3 {
			t.lines.delete_many(0, imin(t.base, t.lines.len))
			t.dropped += t.base
			t.base = 0
		}
		else {}
	}
}

fn (mut t Vt) set_style() {
	if t.params.len == 0 {
		t.cur.style = Style{}
		return
	}
	mut i := 0
	for i < t.params.len {
		p := t.params[i]
		match p {
			0 {
				t.cur.style = Style{}
			}
			1 {
				t.cur.style.bold = true
			}
			2 {
				t.cur.style.dim = true
			}
			4 {
				t.cur.style.underline = true
			}
			7 {
				t.cur.style.inverse = true
			}
			22 {
				t.cur.style.bold = false
				t.cur.style.dim = false
			}
			24 {
				t.cur.style.underline = false
			}
			27 {
				t.cur.style.inverse = false
			}
			30...37 {
				t.cur.style.fg = palette[p - 30]
			}
			39 {
				t.cur.style.fg = default_color
			}
			40...47 {
				t.cur.style.bg = palette[p - 40]
			}
			49 {
				t.cur.style.bg = default_color
			}
			90...97 {
				t.cur.style.fg = palette[p - 90 + 8]
			}
			100...107 {
				t.cur.style.bg = palette[p - 100 + 8]
			}
			38, 48 {
				color, used := extended_color(t.params[i + 1..])
				i += used
				if used > 0 {
					if p == 38 {
						t.cur.style.fg = color
					} else {
						t.cur.style.bg = color
					}
				}
			}
			else {}
		}
		i++
	}
}

// extended_color decodes what follows a 38 or 48: `5;index` or `2;r;g;b`. It returns the
// color and the number of parameters it took.
fn extended_color(params []int) (u32, int) {
	if params.len >= 2 && params[0] == 5 {
		index := iclamp(params[1], 0, 255)
		if index < 16 {
			return palette[index], 2
		}
		if index >= 232 {
			level := u32(8 + (index - 232) * 10)
			return (level << 16) | (level << 8) | level, 2
		}
		cube := index - 16
		return (cube_level(cube / 36) << 16) | (cube_level(cube / 6 % 6) << 8) | cube_level(cube % 6), 2
	}
	if params.len >= 4 && params[0] == 2 {
		r := u32(iclamp(params[1], 0, 255))
		g := u32(iclamp(params[2], 0, 255))
		b := u32(iclamp(params[3], 0, 255))
		return (r << 16) | (g << 8) | b, 4
	}
	return default_color, params.len
}

fn cube_level(step int) u32 {
	return if step == 0 { u32(0) } else { u32(55 + step * 40) }
}

const line_drawing_runes = '◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·'.runes()

fn line_drawing_rune(b u8) rune {
	index := int(b) - 0x60
	return if index < line_drawing_runes.len { line_drawing_runes[index] } else { rune(b) }
}

// line_at returns line number `line`, counted as in Pos.
fn (t &Vt) line_at(line int) Line {
	index := line - t.dropped
	if index < 0 || index >= t.lines.len {
		return Line{}
	}
	return t.lines[index]
}

// text returns the text from a up to b, as it is copied: without the blanks at the ends
// of lines, and without line breaks where the terminal wrapped a long line.
fn (t &Vt) text(a Pos, b Pos) string {
	from, to := if b.before(a) { b, a } else { a, b }
	mut out := []rune{}
	for number in from.line .. to.line + 1 {
		line := t.line_at(number)
		start := if number == from.line { from.col } else { 0 }
		mut end := if number == to.line { imin(to.col, line.cells.len) } else { line.cells.len }
		if !line.wrapped {
			for end > start && line.cells[end - 1].ch == ` ` {
				end--
			}
		}
		for x in start .. end {
			out << line.cells[x].ch
		}
		if number < to.line && !line.wrapped {
			out << `\n`
		}
	}
	return out.string()
}

// word_at returns the ends of the word around a position, for a double click.
fn (t &Vt) word_at(pos Pos) (Pos, Pos) {
	cells := t.line_at(pos.line).cells
	if pos.col >= cells.len || cells[pos.col].ch == ` ` {
		return pos, pos
	}
	mut from := pos.col
	mut to := pos.col + 1
	for from > 0 && cells[from - 1].ch != ` ` {
		from--
	}
	for to < cells.len && cells[to].ch != ` ` {
		to++
	}
	return Pos{pos.line, from}, Pos{pos.line, to}
}

fn imin(a int, b int) int {
	return if a < b { a } else { b }
}

fn imax(a int, b int) int {
	return if a > b { a } else { b }
}

fn iclamp(v int, low int, high int) int {
	return imax(low, imin(v, high))
}
