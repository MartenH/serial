module main

import encoding.binary
import sokol.sapp

// icon.v gives the window its icon, which the taskbar shows too. On Windows, the program file
// has the same icon.ico: see `-icon` in the README.

const icon_file = $embed_file('icon.ico')

struct IconImage {
	width  int
	height int
	pixels []u8 // red, green, blue and alpha, from the top
}

fn set_window_icon() {
	icons := parse_icon(icon_file.to_bytes())
	mut images := [8]sapp.ImageDesc{}
	for i, icon in icons {
		if i < images.len {
			images[i] = sapp.ImageDesc{
				width:  icon.width
				height: icon.height
				pixels: sapp.Range{
					ptr:  icon.pixels.data
					size: usize(icon.pixels.len)
				}
			}
		}
	}
	if icons.len > 0 {
		C.sapp_set_icon(&sapp.IconDesc{
			images: images
		})
	}
}

// parse_icon returns the pictures in an .ico file that are bitmaps with 32 bits per pixel. The
// large one is a PNG: only Windows Explorer needs it.
fn parse_icon(data []u8) []IconImage {
	mut images := []IconImage{}
	if data.len < 6 {
		return images
	}
	for i in 0 .. int(binary.little_endian_u16_at(data, 4)) {
		entry := 6 + 16 * i
		if entry + 16 > data.len {
			break
		}
		at := int(binary.little_endian_u32_at(data, entry + 12))
		if at < 0 || at + 40 > data.len || binary.little_endian_u32_at(data, at) != 40
			|| binary.little_endian_u16_at(data, at + 14) != 32 {
			continue
		}
		width := int(binary.little_endian_u32_at(data, at + 4))
		// The height counts the mask below the picture too.
		height := int(binary.little_endian_u32_at(data, at + 8)) / 2
		if width !in 1 .. 257 || height !in 1 .. 257 || at + 40 + width * height * 4 > data.len {
			continue
		}
		mut pixels := []u8{cap: width * height * 4}
		for y in 0 .. height {
			for x in 0 .. width {
				p := at + 40 + ((height - 1 - y) * width + x) * 4
				pixels << [data[p + 2], data[p + 1], data[p], data[p + 3]]
			}
		}
		images << IconImage{width, height, pixels}
	}
	return images
}
