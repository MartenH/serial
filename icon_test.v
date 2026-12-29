module main

fn test_icon() {
	images := parse_icon(icon_file.to_bytes())
	assert images.map(it.width) == [16, 20, 24, 32, 40, 48, 64]
	for image in images {
		assert image.height == image.width
		assert image.pixels.len == image.width * image.width * 4
		// Blue below the drawing, and nothing in the corners.
		middle := (image.width * (image.width * 7 / 8) + image.width / 2) * 4
		assert image.pixels[middle..middle + 4] == [u8(37), 99, 235, 255]
		assert image.pixels[3] < 128
	}
}

fn test_broken_icon() {
	data := icon_file.to_bytes()
	assert parse_icon([]u8{}) == []
	assert parse_icon(data[..50]) == []
	assert parse_icon(data[..2000]).len == 1
}
