const std = @import("std");
const hidraw = @import("hidraw.zig");
const protocol = @import("protocol.zig");
const color_mod = @import("color.zig");
const RGB = color_mod.RGB;

pub const ControllerError = error{
    UnsupportedProtocol,
    DeviceCommunicationFailed,
};

pub const Controller = struct {
    device: *hidraw.HidrawDevice,
    variant: protocol.ProtocolVariant,

    const Self = @This();

    /// Initialize controller: open device and probe protocol variant.
    pub fn init(device: *hidraw.HidrawDevice) Self {
        const variant = probeProtocol(device);
        return Self{
            .device = device,
            .variant = variant,
        };
    }

    /// Flush any pending responses from the device.
    fn clearResponses(self: *const Self) void {
        var buf: [64]u8 = undefined;
        // Read until timeout (no more data)
        while (true) {
            _ = self.device.read(&buf, 0) catch break;
        }
    }

    /// Send a command and read the response.
    fn sendCommand(self: *const Self, pkt: *const [protocol.PACKET_LEN]u8) ControllerError!void {
        self.clearResponses();
        self.device.writeRetry(pkt) catch return ControllerError.DeviceCommunicationFailed;
        // Read response (20ms timeout like OpenRGB)
        var buf: [64]u8 = undefined;
        _ = self.device.read(&buf, 100) catch {};
    }

    /// Set RGB mode with color and speed.
    pub fn setMode(
        self: *const Self,
        mode: protocol.Mode,
        c: RGB,
        speed: protocol.Speed,
        brightness: protocol.Brightness,
    ) ControllerError!void {
        if (self.variant != .tuf) return ControllerError.UnsupportedProtocol;
        const pkt = protocol.tuf.setMode(mode, c, speed, brightness);
        try self.sendCommand(&pkt);
    }

    /// Apply/save changes to the keyboard (0x50 0x55).
    pub fn applyChanges(self: *const Self) ControllerError!void {
        if (self.variant != .tuf) return ControllerError.UnsupportedProtocol;
        const pkt = protocol.tuf.applyChanges();
        self.clearResponses();
        self.device.writeRetry(&pkt) catch return ControllerError.DeviceCommunicationFailed;
        // Save needs longer timeout (60ms in OpenRGB)
        var buf: [64]u8 = undefined;
        _ = self.device.read(&buf, 200) catch {};
    }

    /// Set brightness level.
    pub fn setBrightness(self: *const Self, level: protocol.Brightness) ControllerError!void {
        if (self.variant != .tuf) return ControllerError.UnsupportedProtocol;
        const pkt = protocol.tuf.setBrightness(level);
        try self.sendCommand(&pkt);
        try self.applyChanges();
    }

    /// Convenience: set static color.
    pub fn setStatic(self: *const Self, c: RGB) ControllerError!void {
        try self.setMode(.static, c, .medium, .max);
        try self.applyChanges();
    }

    /// Convenience: set breathing mode.
    pub fn setBreathing(self: *const Self, c: RGB, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.breathing, c, speed, .max);
        try self.applyChanges();
    }

    /// Convenience: set color cycle mode.
    pub fn setColorCycle(self: *const Self, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.color_cycle, RGB.black, speed, .max);
        try self.applyChanges();
    }

    /// Convenience: set wave mode.
    pub fn setWave(self: *const Self, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.wave, RGB.black, speed, .max);
        try self.applyChanges();
    }

    /// Convenience: set reactive mode.
    pub fn setReactive(self: *const Self, c: RGB, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.reactive, c, speed, .max);
        try self.applyChanges();
    }
};

/// Probe the device to determine which protocol it speaks.
fn probeProtocol(device: *hidraw.HidrawDevice) protocol.ProtocolVariant {
    // Flush any stale data
    var flush_buf: [64]u8 = undefined;
    while (true) {
        _ = device.read(&flush_buf, 0) catch break;
    }

    const query = protocol.tuf.versionQuery();
    device.write(&query) catch return .unknown;

    var buf: [64]u8 = undefined;
    const n = device.read(&buf, 1000) catch return .unknown;

    // TUF devices echo 0x12 in byte[0]
    if (n > 0 and buf[0] == 0x12) {
        return .tuf;
    }

    return .unknown;
}
