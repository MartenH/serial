module main

#include <windows.h>
#include <setupapi.h>
#include <cfgmgr32.h>
#flag windows -lsetupapi -ladvapi32

// DevInfoData mirrors SP_DEVINFO_DATA.
struct DevInfoData {
mut:
	size       u32
	class_guid [16]u8
	dev_inst   u32
	reserved   voidptr
}

fn C.SetupDiGetClassDevsW(guid voidptr, enumerator voidptr, parent voidptr, flags u32) voidptr
fn C.SetupDiEnumDeviceInfo(set voidptr, index u32, data voidptr) int
fn C.SetupDiGetDeviceInstanceIdW(set voidptr, data voidptr, buf voidptr, len u32, needed voidptr) int
fn C.SetupDiGetDeviceRegistryPropertyW(set voidptr, data voidptr, property u32, typ voidptr, buf voidptr, size u32, needed voidptr) int
fn C.SetupDiGetDevicePropertyW(set voidptr, data voidptr, key voidptr, typ voidptr, buf voidptr, size u32, needed voidptr, flags u32) int
fn C.SetupDiOpenDevRegKey(set voidptr, data voidptr, scope u32, profile u32, typ u32, access u32) voidptr
fn C.SetupDiDestroyDeviceInfoList(set voidptr) int
fn C.CM_Get_Parent(parent voidptr, dev_inst u32, flags u32) int
fn C.CM_Get_Device_IDW(dev_inst u32, buf voidptr, len u32, flags u32) int
fn C.RegEnumValueW(key voidptr, index u32, name voidptr, name_len voidptr, reserved voidptr, typ voidptr, data voidptr, data_len voidptr) i32

const digcf_present = u32(2)
const spdrp_friendlyname = u32(12)
const dics_flag_global = u32(1)
const direg_dev = u32(1)
const key_read = u32(0x20019)
const hkey_local_machine = unsafe { voidptr(u64(0xffffffff80000002)) }

// The device classes Ports (COM & LPT) and Modem, as GUIDs are laid out in memory.
const class_ports = [u8(0x78), 0xe9, 0x36, 0x4d, 0x25, 0xe3, 0xce, 0x11, 0xbf, 0xc1, 0x08, 0x00,
	0x2b, 0xe1, 0x03, 0x18]!
const class_modem = [u8(0x6d), 0xe9, 0x36, 0x4d, 0x25, 0xe3, 0xce, 0x11, 0xbf, 0xc1, 0x08, 0x00,
	0x2b, 0xe1, 0x03, 0x18]!
// DEVPKEY_Device_BusReportedDeviceDesc: the product name from the device itself.
const key_bus_description = [u8(0x7e), 0x94, 0x0b, 0x54, 0x40, 0x8b, 0xbc, 0x45, 0xa8, 0xa2, 0x6a,
	0x0b, 0x89, 0x4c, 0xbd, 0xa2, 0x04, 0x00, 0x00, 0x00]!

// list_ports asks the Windows device manager for the ports that are present, and adds
// those it does not know but which are open to programs (virtual ports, mostly).
fn list_ports() []PortInfo {
	mut ports := []PortInfo{}
	add_class_ports(voidptr(&class_ports[0]), mut ports)
	add_class_ports(voidptr(&class_modem[0]), mut ports)
	for name in serialcomm_names() {
		if !ports.any(it.name == name) {
			ports << PortInfo{
				path: name
				name: name
			}
		}
	}
	sort_ports(mut ports)
	return ports
}

fn add_class_ports(class voidptr, mut ports []PortInfo) {
	set := C.SetupDiGetClassDevsW(class, unsafe { nil }, unsafe { nil }, digcf_present)
	if set == voidptr(-1) {
		return
	}
	defer {
		C.SetupDiDestroyDeviceInfoList(set)
	}
	for i in u32(0) .. 1024 {
		mut data := DevInfoData{
			size: sizeof(DevInfoData)
		}
		if C.SetupDiEnumDeviceInfo(set, i, voidptr(&data)) == 0 {
			break
		}
		name := port_name(set, &data)
		if !name.to_upper().starts_with('COM') || ports.any(it.name == name) {
			continue
		}
		mut buf := [512]u16{}
		size := u32(sizeof(buf) - 2)
		mut id := ''
		if C.SetupDiGetDeviceInstanceIdW(set, voidptr(&data), voidptr(&buf[0]), 511, unsafe { nil }) != 0 {
			id = unsafe { string_from_wide(&buf[0]) }
		}
		mut parent := ''
		mut parent_inst := u32(0)
		buf = [512]u16{}
		if C.CM_Get_Parent(voidptr(&parent_inst), data.dev_inst, 0) == 0
			&& C.CM_Get_Device_IDW(parent_inst, voidptr(&buf[0]), 511, 0) == 0 {
			parent = unsafe { string_from_wide(&buf[0]) }
		}
		vid, pid, serial, iface, usb := parse_windows_id(id, parent)
		mut description := ''
		mut typ := u32(0)
		buf = [512]u16{}
		if usb && C.SetupDiGetDevicePropertyW(set, voidptr(&data), voidptr(&key_bus_description[0]), voidptr(&typ), voidptr(&buf[0]), size, unsafe { nil }, 0) != 0 {
			description = unsafe { string_from_wide(&buf[0]) }.trim_space()
		}
		if description == '' {
			buf = [512]u16{}
			if C.SetupDiGetDeviceRegistryPropertyW(set, voidptr(&data), spdrp_friendlyname, unsafe { nil }, voidptr(&buf[0]), size, unsafe { nil }) != 0 {
				// "USB Serial Device (COM5)": the port is shown anyway.
				description = unsafe { string_from_wide(&buf[0]) }.replace('(${name})', '').trim_space()
			}
		}
		ports << PortInfo{
			path:        name
			name:        name
			description: description
			usb:         usb
			vid:         vid
			pid:         pid
			serial:      serial
			iface:       iface
		}
	}
}

// port_name reads the COM name that Windows gave a device.
fn port_name(set voidptr, data &DevInfoData) string {
	key := C.SetupDiOpenDevRegKey(set, voidptr(data), dics_flag_global, 0, direg_dev, key_read)
	if key == voidptr(-1) {
		return ''
	}
	defer {
		C.RegCloseKey(key)
	}
	mut buf := [64]u16{}
	mut size := u32(sizeof(buf) - 2)
	if C.RegQueryValueExW(key, 'PortName'.to_wide(), unsafe { nil }, unsafe { nil }, unsafe { &u8(&buf[0]) }, &size) != 0 {
		return ''
	}
	return unsafe { string_from_wide(&buf[0]) }
}

// serialcomm_names lists the port names that drivers have registered.
fn serialcomm_names() []string {
	mut names := []string{}
	mut key := unsafe { nil }
	if C.RegOpenKeyExW(hkey_local_machine, 'HARDWARE\\DEVICEMAP\\SERIALCOMM'.to_wide(), 0, key_read, voidptr(&key)) != 0 {
		return names
	}
	defer {
		C.RegCloseKey(key)
	}
	for i in u32(0) .. 1024 {
		mut value := [256]u16{}
		mut value_len := u32(255)
		mut buf := [64]u16{}
		mut size := u32(sizeof(buf) - 2)
		if C.RegEnumValueW(key, i, voidptr(&value[0]), voidptr(&value_len), unsafe { nil }, unsafe { nil }, voidptr(&buf[0]), voidptr(&size)) != 0 {
			break
		}
		names << unsafe { string_from_wide(&buf[0]) }
	}
	return names
}
