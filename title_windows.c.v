module main

import sokol.sapp

#flag -ldwmapi
#include <dwmapi.h>

fn C.DwmSetWindowAttribute(window voidptr, attribute u32, value voidptr, size u32) int
fn C.SetWindowPos(hwnd voidptr, hwnd_insert_after voidptr, x int, y int, cx int, cy int, flags u32) int

const dwmwa_use_immersive_dark_mode = 20
// SWP_NOSIZE, SWP_NOMOVE, SWP_NOZORDER, SWP_NOACTIVATE and SWP_FRAMECHANGED
const only_redraw_frame = 0x37

// set_title_bar makes the title bar dark or light. A Windows that is too old ignores it.
fn set_title_bar(dark bool) {
	window := sapp.win32_get_hwnd()
	value := int(dark)
	C.DwmSetWindowAttribute(window, dwmwa_use_immersive_dark_mode, &value, sizeof(value))
	C.SetWindowPos(window, unsafe { nil }, 0, 0, 0, 0, only_redraw_frame)
}
