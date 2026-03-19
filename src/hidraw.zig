const std = @import("std");
const posix = std.posix;

/// HID device info returned by HIDIOCGRAWINFO ioctl.
pub const HidrawDevInfo = extern struct {
    bustype: u32,
    vendor: i16,
    product: i16,
};

/// Linux hidraw ioctl numbers (computed at comptime).
/// _IOR(type, nr, size) = direction(2) << 30 | size(14) << 16 | type(8) << 8 | nr(8)
const HIDRAW_MAGIC = 'H';

fn ioc(dir: u32, typ: u8, nr: u8, size: u32) u32 {
    return (dir << 30) | (size << 16) | (@as(u32, typ) << 8) | nr;
}

const IOC_READ: u32 = 2;
const IOC_WRITE: u32 = 1;
const IOC_READWRITE: u32 = 3;

/// HIDIOCGRAWINFO — get device info (bustype, vendor, product)
const HIDIOCGRAWINFO = ioc(IOC_READ, HIDRAW_MAGIC, 0x03, @sizeOf(HidrawDevInfo));

/// HIDIOCGRAWNAME(len) — get device name string
fn HIDIOCGRAWNAME(comptime len: u32) u32 {
    return ioc(IOC_READ, HIDRAW_MAGIC, 0x04, len);
}

/// HIDIOCGRAWPHYS(len) — get physical address string
fn HIDIOCGRAWPHYS(comptime len: u32) u32 {
    return ioc(IOC_READ, HIDRAW_MAGIC, 0x05, len);
}

/// HIDIOCSFEATURE(len) — send feature report
fn HIDIOCSFEATURE(len: u32) u32 {
    return ioc(IOC_READWRITE, HIDRAW_MAGIC, 0x06, len);
}

/// HIDIOCGFEATURE(len) — get feature report
fn HIDIOCGFEATURE(len: u32) u32 {
    return ioc(IOC_READWRITE, HIDRAW_MAGIC, 0x07, len);
}

pub const HidrawError = error{
    DeviceNotFound,
    AccessDenied,
    ReadTimeout,
    WriteFailed,
    IoctlFailed,
    Unexpected,
};

pub const HidrawDevice = struct {
    fd: posix.fd_t,
    path: []const u8,

    const Self = @This();

    /// Open a hidraw device by path (e.g., "/dev/hidraw4").
    pub fn open(path: []const u8) HidrawError!Self {
        const fd = posix.open(path, .{ .ACCMODE = .RDWR }, 0) catch |err| {
            return switch (err) {
                error.FileNotFound => HidrawError.DeviceNotFound,
                error.AccessDenied => HidrawError.AccessDenied,
                else => HidrawError.Unexpected,
            };
        };
        return Self{ .fd = fd, .path = path };
    }

    /// Close the device.
    pub fn close(self: *Self) void {
        posix.close(self.fd);
        self.fd = -1;
    }

    /// Write a raw HID report. The first byte is the report ID.
    pub fn write(self: *const Self, data: []const u8) HidrawError!void {
        const n = posix.write(self.fd, data) catch {
            return HidrawError.WriteFailed;
        };
        if (n != data.len) {
            return HidrawError.WriteFailed;
        }
    }

    /// Write with a single retry after 50ms delay.
    pub fn writeRetry(self: *const Self, data: []const u8) HidrawError!void {
        self.write(data) catch {
            std.time.sleep(50 * std.time.ns_per_ms);
            return self.write(data);
        };
    }

    /// Read a HID report with a timeout (milliseconds). Returns bytes read, or ReadTimeout.
    pub fn read(self: *const Self, buf: []u8, timeout_ms: i32) HidrawError!usize {
        var fds = [_]posix.pollfd{.{
            .fd = self.fd,
            .events = posix.POLL.IN,
            .revents = 0,
        }};
        const n = posix.poll(&fds, timeout_ms) catch {
            return HidrawError.Unexpected;
        };
        if (n == 0) {
            return HidrawError.ReadTimeout;
        }
        const bytes_read = posix.read(self.fd, buf) catch {
            return HidrawError.Unexpected;
        };
        return bytes_read;
    }

    /// Get device info (bustype, vendor ID, product ID).
    pub fn getInfo(self: *const Self) HidrawError!HidrawDevInfo {
        var info: HidrawDevInfo = undefined;
        const ret = std.os.linux.ioctl(self.fd, HIDIOCGRAWINFO, @intFromPtr(&info));
        if (@as(isize, @bitCast(ret)) < 0) {
            return HidrawError.IoctlFailed;
        }
        return info;
    }

    /// Get the device name string.
    pub fn getName(self: *const Self, buf: []u8) HidrawError![]const u8 {
        const ret = std.os.linux.ioctl(self.fd, HIDIOCGRAWNAME(256), @intFromPtr(buf.ptr));
        const signed: isize = @bitCast(ret);
        if (signed < 0) {
            return HidrawError.IoctlFailed;
        }
        const len: usize = @intCast(signed);
        // ioctl returns length including null terminator
        if (len > 0 and buf[len - 1] == 0) {
            return buf[0 .. len - 1];
        }
        return buf[0..len];
    }

    /// Get physical address string.
    pub fn getPhys(self: *const Self, buf: []u8) HidrawError![]const u8 {
        const ret = std.os.linux.ioctl(self.fd, HIDIOCGRAWPHYS(256), @intFromPtr(buf.ptr));
        const signed: isize = @bitCast(ret);
        if (signed < 0) {
            return HidrawError.IoctlFailed;
        }
        const len: usize = @intCast(signed);
        if (len > 0 and buf[len - 1] == 0) {
            return buf[0 .. len - 1];
        }
        return buf[0..len];
    }

    /// Send a feature report via HIDIOCSFEATURE ioctl.
    pub fn sendFeatureReport(self: *const Self, data: []const u8) HidrawError!void {
        const ret = std.os.linux.ioctl(self.fd, HIDIOCSFEATURE(@intCast(data.len)), @intFromPtr(data.ptr));
        if (@as(isize, @bitCast(ret)) < 0) {
            return HidrawError.IoctlFailed;
        }
    }

    /// Get a feature report via HIDIOCGFEATURE ioctl.
    /// buf[0] must be set to the report ID before calling.
    pub fn getFeatureReport(self: *const Self, buf: []u8) HidrawError!usize {
        const ret = std.os.linux.ioctl(self.fd, HIDIOCGFEATURE(@intCast(buf.len)), @intFromPtr(buf.ptr));
        const signed: isize = @bitCast(ret);
        if (signed < 0) {
            return HidrawError.IoctlFailed;
        }
        return @intCast(signed);
    }

    /// Format device info as a human-readable string for diagnostics.
    pub fn formatInfo(self: *const Self, writer: anytype) !void {
        var name_buf: [256]u8 = undefined;
        const name = self.getName(&name_buf) catch "unknown";

        const info = self.getInfo() catch {
            try writer.print("Device: {s} (info unavailable)\n", .{self.path});
            return;
        };

        try writer.print("Device: {s}\n", .{self.path});
        try writer.print("  Name:    {s}\n", .{name});
        try writer.print("  VID:PID: {x:0>4}:{x:0>4}\n", .{
            @as(u16, @bitCast(info.vendor)),
            @as(u16, @bitCast(info.product)),
        });
        try writer.print("  Bus:     {d}\n", .{info.bustype});
    }
};
