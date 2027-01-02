module main

import ui

// theme.v has the colors of the window and of the terminal in it.

const theme_ids = ['light', 'dark', 'mixed']
const theme_titles = ['Light', 'Dark', 'Light, dark terminal']

const min_font = 8
const max_font = 32

struct Theme {
	dark    bool // for the title bar, which Windows draws
	page    u32
	tabs    u32 // behind the tabs
	line    u32
	control u32 // buttons and lists
	chosen  u32 // the line of a list that Enter or a click takes
	text    u32
	muted   u32
	accent  u32
	good    u32
	wait    u32
	off     u32
	screen  ScreenColors
}

struct ScreenColors {
	dark      bool
	back      u32
	text      u32
	selection u32
	cursor    u32
	scrollbar u32
	// The 16 colors that programs choose by number.
	colors [16]u32
}

const dark_screen = ScreenColors{
	dark:      true
	back:      0x14171c
	text:      0xd6dbe4
	selection: 0x2f4b7c
	cursor:    0x8b95a7
	scrollbar: 0x4a5261
	colors:    [u32(0x4b5261), 0xe5616b, 0x8fc379, 0xe2b86b, 0x5fa8f0, 0xc77ddb, 0x54b7c2, 0xc9ced8,
		0x6b7280, 0xff7b86, 0xa9dc93, 0xf5cf86, 0x7fbcff, 0xdb97ee, 0x71d0db, 0xffffff]!
}

// On white, yellow and the like have to be much darker to be readable.
const light_screen = ScreenColors{
	back:      0xffffff
	text:      0x1f2733
	selection: 0xbcd6ff
	cursor:    0x667085
	scrollbar: 0xc0c8d3
	colors:    [u32(0x24292f), 0xc4202b, 0x1a7f37, 0x8f6200, 0x0960cf, 0x8742c9, 0x167380, 0x667080,
		0x57606a, 0xa40e26, 0x116329, 0x7a5200, 0x0a4fa8, 0x6b2fae, 0x0f5b66, 0x3d4653]!
}

const light_theme = Theme{
	page:    0xf3f5f8
	tabs:    0xe2e6ec
	line:    0xcfd6df
	control: 0xffffff
	chosen:  0xdbe7fd
	text:    0x1f2733
	muted:   0x667085
	accent:  0x2563eb
	good:    0x22a35a
	wait:    0xe09f1f
	off:     0x98a2b3
	screen:  light_screen
}

const dark_theme = Theme{
	dark:    true
	page:    0x20242c
	tabs:    0x181b21
	line:    0x3c4451
	control: 0x2a303a
	chosen:  0x34507f
	text:    0xdfe4ec
	muted:   0x97a1b1
	accent:  0x6c9bff
	good:    0x35b56b
	wait:    0xe0a63a
	off:     0x6b7585
	screen:  dark_screen
}

fn theme_of(id string) Theme {
	return match id {
		'light' {
			light_theme
		}
		'dark' {
			dark_theme
		}
		else {
			Theme{
				...light_theme
				screen: dark_screen
			}
		}
	}
}

fn (t &Theme) normal() ui.TextStyle {
	return ui.TextStyle{
		color: t.text
		size:  13
	}
}

fn (t &Theme) small() ui.TextStyle {
	return ui.TextStyle{
		color: t.muted
		size:  12
	}
}

fn (t &Theme) centered() ui.TextStyle {
	return ui.TextStyle{
		color: t.text
		size:  13
		align: .center
	}
}

// outlined is how buttons and lists look.
fn (t &Theme) outlined() ui.BoxStyle {
	return ui.BoxStyle{
		bg:            t.control
		radius:        5
		border_color:  t.line
		border_left:   1
		border_top:    1
		border_right:  1
		border_bottom: 1
	}
}

fn (t &Theme) link(link Link) u32 {
	return match link {
		.connected { t.good }
		.connecting, .waiting { t.wait }
		.disconnected { t.off }
	}
}

// cell returns the colors of a character and of what is behind it.
fn (s &ScreenColors) cell(style Style) (u32, u32) {
	// A program that sets the background too has chosen two colors that go together: the
	// colors made for a white background would spoil that.
	plain := style.bg == default_color
	mut bg := if plain { s.back } else { rgb(style.bg, dark_screen) }
	mut fg := if style.fg != default_color {
		rgb(style.fg, if plain { *s } else { dark_screen })
	} else if plain || s.dark || is_light(bg) {
		s.text
	} else {
		dark_screen.text
	}
	if style.inverse {
		fg, bg = bg, fg
	}
	if style.dim {
		fg = mix(fg, bg)
	}
	return fg, bg
}

fn rgb(color u32, screen ScreenColors) u32 {
	return if color & numbered != 0 { screen.colors[color & 15] } else { color }
}

fn is_light(color u32) bool {
	r, g, b := (color >> 16) & 0xff, (color >> 8) & 0xff, color & 0xff
	return 299 * r + 587 * g + 114 * b > 128 * 1000
}

fn mix(a u32, b u32) u32 {
	return ((a >> 1) & 0x7f7f7f) + ((b >> 1) & 0x7f7f7f)
}
