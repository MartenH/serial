module main

fn colors(screen ScreenColors, style Style) []u32 {
	fg, bg := screen.cell(style)
	return [fg, bg]
}

fn test_cell_colors() {
	dark, light := dark_screen, light_screen
	assert colors(dark, Style{}) == [dark.text, dark.back]
	assert colors(light, Style{}) == [light.text, light.back]
	assert colors(light, Style{ inverse: true }) == [light.back, light.text]
	// A color by number depends on the theme, another one does not.
	assert colors(dark, Style{ fg: numbered | 3 }) == [dark.colors[3], dark.back]
	assert colors(light, Style{ fg: numbered | 3 }) == [light.colors[3], light.back]
	assert colors(light, Style{ fg: 0x123456 }) == [u32(0x123456), light.back]
	// With a background of its own, both colors are the usual ones.
	assert colors(light, Style{ fg: numbered | 7, bg: numbered | 4 }) == [
		dark.colors[7],
		dark.colors[4],
	]
	assert colors(light, Style{ bg: 0x000080 }) == [dark.text, u32(0x000080)]
	assert colors(light, Style{ bg: 0xffff00 }) == [light.text, u32(0xffff00)]
}

fn test_light_colors_are_readable_on_white() {
	for color in light_screen.colors {
		assert !is_light(color)
	}
}

fn test_themes() {
	assert theme_ids.len == theme_titles.len
	assert theme_of('dark').dark && theme_of('dark').screen.dark
	assert !theme_of('light').dark && !theme_of('light').screen.dark
	assert !theme_of('mixed').dark && theme_of('mixed').screen.dark
}
