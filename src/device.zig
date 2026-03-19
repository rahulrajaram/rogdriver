const std = @import("std");

pub const VENDOR_ID: u16 = 0x0B05;
pub const PRODUCT_ID: u16 = 0x1B04;
pub const TARGET_INTERFACE: u8 = 1; // Vendor control interface

pub const DeviceInfo = struct {
    hidraw_path: [64]u8,
    hidraw_path_len: usize,
    interface_num: u8,
    vid: u16,
    pid: u16,

    pub fn getPath(self: *const DeviceInfo) []const u8 {
        return self.hidraw_path[0..self.hidraw_path_len];
    }
};

pub const DiscoveryError = error{
    DeviceNotFound,
    SysfsError,
};

/// Scan /sys/class/hidraw/ to find the ROG Falchion RX on the vendor control interface.
/// Returns the /dev/hidrawN path for Interface 1.
pub fn findDevice() DiscoveryError!DeviceInfo {
    return findDeviceWithIds(VENDOR_ID, PRODUCT_ID, TARGET_INTERFACE);
}

/// Find a HID device by VID, PID, and interface number.
pub fn findDeviceWithIds(vid: u16, pid: u16, iface: u8) DiscoveryError!DeviceInfo {
    const sysfs_path = "/sys/class/hidraw";
    var dir = std.fs.openDirAbsolute(sysfs_path, .{ .iterate = true }) catch {
        return DiscoveryError.SysfsError;
    };
    defer dir.close();

    var iter = dir.iterate();
    while (iter.next() catch null) |entry| {
        if (!std.mem.startsWith(u8, entry.name, "hidraw")) continue;

        // Read the uevent file for the parent HID device
        // Path: /sys/class/hidraw/hidrawN/device/uevent
        var path_buf: [256]u8 = undefined;
        const uevent_path = std.fmt.bufPrint(&path_buf, "{s}/{s}/device/uevent", .{ sysfs_path, entry.name }) catch continue;

        const uevent_content = readFileContents(uevent_path) catch continue;

        const parsed = parseUevent(&uevent_content) orelse continue;

        if (parsed.vid == vid and parsed.pid == pid and parsed.interface_num == iface) {
            var result = DeviceInfo{
                .hidraw_path = undefined,
                .hidraw_path_len = 0,
                .interface_num = iface,
                .vid = vid,
                .pid = pid,
            };
            const dev_path = std.fmt.bufPrint(&result.hidraw_path, "/dev/{s}", .{entry.name}) catch continue;
            result.hidraw_path_len = dev_path.len;
            return result;
        }
    }

    return DiscoveryError.DeviceNotFound;
}

const ParsedUevent = struct {
    vid: u16,
    pid: u16,
    interface_num: u8,
};

fn parseUevent(content: *const [4096]u8) ?ParsedUevent {
    // Look for HID_ID line: HID_ID=0003:00000B05:00001B04
    // and HID_PHYS line which contains the interface number
    var vid: ?u16 = null;
    var pid: ?u16 = null;
    var iface: ?u8 = null;

    var line_iter = std.mem.splitScalar(u8, content, '\n');
    while (line_iter.next()) |line| {
        if (line.len == 0) continue;

        if (std.mem.startsWith(u8, line, "HID_ID=")) {
            // Format: HID_ID=BBBB:VVVVVVVV:PPPPPPPP
            const val = line["HID_ID=".len..];
            // Skip bustype (find first colon)
            const first_colon = std.mem.indexOfScalar(u8, val, ':') orelse continue;
            const after_bus = val[first_colon + 1 ..];
            const second_colon = std.mem.indexOfScalar(u8, after_bus, ':') orelse continue;

            const vid_str = after_bus[0..second_colon];
            const pid_str = after_bus[second_colon + 1 ..];

            // Trim to last 4 hex chars (VID/PID are 8-char zero-padded)
            vid = parseHexU16(vid_str);
            pid = parseHexU16(pid_str);
        }

        if (std.mem.startsWith(u8, line, "HID_PHYS=")) {
            // Format: HID_PHYS=usb-0000:00:14.0-5/input1
            // The interface number is after the last "input"
            const val = line["HID_PHYS=".len..];
            if (std.mem.lastIndexOf(u8, val, "input")) |idx| {
                const num_str = val[idx + "input".len ..];
                iface = std.fmt.parseInt(u8, num_str, 10) catch null;
            }
        }
    }

    if (vid != null and pid != null and iface != null) {
        return ParsedUevent{
            .vid = vid.?,
            .pid = pid.?,
            .interface_num = iface.?,
        };
    }
    return null;
}

fn parseHexU16(s: []const u8) ?u16 {
    // Parse hex string, possibly zero-padded (e.g., "00000B05")
    var result: u16 = 0;
    for (s) |c| {
        const digit: u16 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => return null,
        };
        result = result *% 16 +% digit;
    }
    return result;
}

fn readFileContents(path: []const u8) ![4096]u8 {
    var buf: [4096]u8 = @splat(0);
    const file = std.fs.openFileAbsolute(path, .{}) catch return error.SysfsError;
    defer file.close();
    _ = file.readAll(&buf) catch return error.SysfsError;
    return buf;
}

/// List all hidraw devices and their info (for diagnostics).
pub fn listAllDevices(writer: anytype) !void {
    const sysfs_path = "/sys/class/hidraw";
    var dir = std.fs.openDirAbsolute(sysfs_path, .{ .iterate = true }) catch {
        try writer.print("Cannot open {s}\n", .{sysfs_path});
        return;
    };
    defer dir.close();

    var iter = dir.iterate();
    while (iter.next() catch null) |entry| {
        if (!std.mem.startsWith(u8, entry.name, "hidraw")) continue;

        var path_buf: [256]u8 = undefined;
        const uevent_path = std.fmt.bufPrint(&path_buf, "{s}/{s}/device/uevent", .{ sysfs_path, entry.name }) catch continue;

        const uevent_content = readFileContents(uevent_path) catch continue;
        const parsed = parseUevent(&uevent_content);

        try writer.print("/dev/{s}", .{entry.name});
        if (parsed) |p| {
            try writer.print(" — VID:{x:0>4} PID:{x:0>4} IF:{d}", .{ p.vid, p.pid, p.interface_num });
        }
        try writer.print("\n", .{});
    }
}
