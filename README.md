# Serial terminal

A really simple serial terminal for Windows and Linux, written in V with
[vlang/ui](https://github.com/vlang/ui).

- It finds the USB serial ports. With one plugged in, it opens it at once; with several,
  it shows a list to pick from, which follows what you plug in and unplug.
- The next time, it opens the terminals you had open, beside each other as they were and with
  the same settings. One whose device is missing waits for it. When none of the devices is
  there but others are, it starts as the first time.
- **+** (or Ctrl+Shift+T) opens another terminal in a new tab: pick its port and go.
- Terminals can be beside each other: drag a tab to the left or right side of the window, or
  press the button next to **+** (or Ctrl+Shift+D). Drag it back to the other tabs to undo
  that. The line between two terminals can be dragged too.
- The toolbar has the baud rate, and **+** next to it shows the other settings: data bits,
  parity and stop bits, flow control, what Enter sends, and echo.
- The gear at the right has the font size (also Ctrl and the mouse wheel) and the theme:
  light, dark, or light with a dark terminal.
- The settings of every port are saved and used the next time, also when the device comes
  back as another COM port (that takes a device with a USB serial number). A new port
  starts with the settings you used last, at first 115200 8N1.
- When a device is unplugged or resets, the terminal waits for it and connects again.
  **Disconnect** releases the port, for example to flash the device.
- Colors and cursor movement (VT100/xterm) work, so shells and full-screen programs on the
  device do too. 10,000 lines of history.

## Keys

| | |
|---|---|
| Typing | goes to the device at once |
| Ctrl+letter | the control character; Ctrl+C copies instead while text is selected |
| Ctrl+Shift+C, Ctrl+V, Shift+Insert | copy, paste, paste |
| Right mouse button | copies the selected text, or pastes |
| Ctrl+mouse wheel | the font size |
| Mouse wheel, Shift+Page Up/Down, Shift+Home/End | the history |
| Ctrl+Shift+T, Ctrl+Shift+W, Ctrl+Tab | new tab, close tab, next tab |
| Ctrl+Shift+D | put the tab beside the others |

Ports can also be named on the command line, each with a baud rate if you like:
`serial_terminal COM5 COM7 9600`.

The settings, and what was open, are in `%AppData%\serial-terminal\settings.json` on Windows and
`~/.config/serial-terminal/settings.json` on Linux. Any baud rate the port supports can be
set there, if it is not in the list.

## Download

GitHub builds every change to `main` for Windows and Linux. Open the newest run under
[Build](https://github.com/MartenH/serial/actions/workflows/build.yml) and take
`serial_terminal.exe` from its artifacts (you have to be signed in to GitHub, and it keeps
them for 90 days).

## Build

vlang/ui changes daily, so use the version this was made with, and V 0.5.3 from
2026-12-16 (`a9c119a`) or newer:

```sh
git clone https://github.com/MartenH/serial
git clone https://github.com/vlang/ui ~/.vmodules/ui
git -C ~/.vmodules/ui checkout ff934e46656379ee41b37729865597fbbf00c8fe
```

V draws text a little blurred and too high. `gg-text.patch` corrects that; it goes in the
folder of V:

```sh
git -C <folder of V> apply "$PWD/gg-text.patch"
```

On Windows V's module path is `%USERPROFILE%\.vmodules`. The other commands are for the folder of this repository.

Windows, with MinGW-w64 gcc:

```sh
v -prod -cc gcc -d ui_custom_rendering -subsystem windows -icon icon.ico -o serial_terminal.exe .
```

Linux (`xclip` or `wl-clipboard` is needed for copy and paste, and your user has to be
in the group that may open the ports, usually `dialout`):

```sh
sudo apt install build-essential libgl-dev libegl-dev libx11-dev libxi-dev libxcursor-dev \
	libxrandr-dev libwayland-dev libxkbcommon-dev xclip
v -prod -cc gcc -o serial_terminal .
```

`v test .` runs the tests; on Linux they talk to pseudo terminals in place of a device.
