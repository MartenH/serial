module main

import math

// window_with has a pane for every list of tab ids, in a window with room for three panes.
fn window_with(panes ...[]int) App {
	mut app := App{}
	for ids in panes {
		app.panes << &Pane{
			tabs: ids.map(&Tab{
				id: it
			})
		}
	}
	app.place_panes(1300, 600)
	return app
}

fn (app &App) ids() [][]int {
	return app.panes.map(it.tabs.map(it.id))
}

fn (mut app App) drag_to(id int, x f64, y f64) bool {
	to := app.drop_at(id, x, y) or { return false }
	app.drop(id, to)
	app.place_panes(1300, 600)
	return true
}

fn test_a_tab_goes_beside_the_others() {
	mut app := window_with([1, 2])
	assert app.drag_to(2, 1290, 300)
	assert app.ids() == [[1], [2]]
	assert app.focus == 1
	assert app.panes.map(it.frame.width) == [648.0, 647]
	assert app.panes[1].frame.x == 653
	// To the left of the first one, and back into its tabs.
	assert app.drag_to(2, 10, 300)
	assert app.ids() == [[2], [1]]
	assert app.focus == 0
	assert app.drag_to(2, 1000, 300)
	assert app.ids() == [[1, 2]]
	assert app.tab().id == 2
}

fn test_a_tab_moves_among_tabs() {
	mut app := window_with([1, 2, 3], [4])
	assert app.drag_to(1, 645, 10) // behind the last one
	assert app.ids() == [[2, 3, 1], [4]]
	assert app.drag_to(1, 8, 10)
	assert app.ids() == [[1, 2, 3], [4]]
	assert app.drag_to(2, app.panes[1].frame.x + 8, 10)
	assert app.ids() == [[1, 3], [2, 4]]
	assert app.focus == 1 && app.tab().id == 2
}

fn test_a_tab_stays() {
	mut app := window_with([1], [2, 3])
	assert !app.drag_to(1, 10, 300) // alone, and already there
	assert !app.drag_to(1, 300, 300)
	assert !app.drag_to(1, app.panes[1].frame.x + 10, 300) // already on that side
	assert !app.drag_to(3, app.panes[1].frame.x + 300, 300)
	assert !app.drag_to(2, app.panes[1].frame.x + 8, 10)
	assert !app.drag_to(1, -20, 300)
	assert app.ids() == [[1], [2, 3]]
}

fn test_a_full_window_takes_tabs_only() {
	mut app := window_with([1], [2], [3, 4])
	assert app.drag_to(4, 5, 300)
	assert app.ids() == [[1, 4], [2], [3]]
	// Moving a pane does not need more room.
	assert app.drag_to(3, 5, 300)
	assert app.ids() == [[3], [1, 4], [2]]
}

fn test_closing_the_last_tab_of_a_pane() {
	mut app := window_with([1], [2, 3], [4])
	app.show(4)
	app.close_tab(4)
	assert app.ids() == [[1], [2, 3]]
	assert app.focus == 1
	app.close_tab(1)
	assert app.focus == 0 && app.ids() == [[2, 3]]
	app.close_tab(2)
	app.close_tab(3)
	assert app.panes.len == 1 && app.panes[0].tabs.len == 1
	assert isnil(app.tab().session)
}

fn test_split() {
	mut app := window_with([1, 2])
	app.next_id = 5
	app.split_pane()
	assert app.ids() == [[2], [1]]
	app.split_pane()
	assert app.ids() == [[2], [1], [5]] && app.focus == 2
	app.place_panes(1300, 600)
	assert app.panes.map(it.frame.width) == [430.0, 430, 430]
	app.split_pane() // no room for a fourth
	assert app.panes.len == 3
}

fn test_widths() {
	assert divide([1.0, 1], 1001, 400) == [501.0, 500]
	assert divide([3.0, 1], 1000, 400) == [600.0, 400]
	assert divide([1.0, 1], 500, 400) == [250.0, 250]
	assert divide([8.0, 1, 1], 1300, 400) == [500.0, 400, 400]
	mut app := window_with([1], [2])
	app.resize_panes(0, 802.5)
	app.place_panes(1300, 600)
	assert app.panes.map(it.frame.width) == [800.0, 495]
	app.resize_panes(0, 1290)
	app.place_panes(1300, 600)
	assert math.abs(app.panes[1].frame.width - min_pane) < 1
}
