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

    /// Set RGB mode with color, speed, and color_mode (0=specific, 1=random/rainbow).
    pub fn setModeEx(
        self: *const Self,
        mode: protocol.Mode,
        c: RGB,
        speed: protocol.Speed,
        brightness: protocol.Brightness,
        color_mode: u8,
    ) ControllerError!void {
        if (self.variant != .tuf) return ControllerError.UnsupportedProtocol;
        const pkt = protocol.tuf.setMode(mode, c, speed, brightness, color_mode);
        try self.sendCommand(&pkt);
    }

    /// Set RGB mode with a specific color.
    pub fn setMode(
        self: *const Self,
        mode: protocol.Mode,
        c: RGB,
        speed: protocol.Speed,
        brightness: protocol.Brightness,
    ) ControllerError!void {
        try self.setModeEx(mode, c, speed, brightness, 0);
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

    /// Convenience: set color cycle mode (rainbow).
    pub fn setColorCycle(self: *const Self, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.color_cycle, RGB.black, speed, .max);
        try self.applyChanges();
    }

    /// Convenience: set starry night mode.
    pub fn setStarryNight(self: *const Self, c: RGB, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.starry_night, c, speed, .max);
        try self.applyChanges();
    }

    /// Convenience: set rain drop mode.
    pub fn setRainDrop(self: *const Self, c: RGB, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.rain_drop, c, speed, .max);
        try self.applyChanges();
    }

    /// Convenience: set reactive mode.
    pub fn setReactive(self: *const Self, c: RGB, speed: protocol.Speed) ControllerError!void {
        try self.setMode(.reactive, c, speed, .max);
        try self.applyChanges();
    }

    /// Attempt per-key rainbow gradient using direct mode.
    /// Sends colors for num_leds LEDs, with rainbow distributed left-to-right.
    pub fn setRainbowDirect(self: *const Self, num_leds: u16, writer: anytype) ControllerError!void {
        if (self.variant != .tuf) return ControllerError.UnsupportedProtocol;

        // Switch to direct mode
        try self.setMode(.direct, RGB.black, .medium, .max);

        // VIBGYOR stops
        const stops = [_]RGB{
            .{ .r = 148, .g = 0, .b = 211 }, // Violet
            .{ .r = 75, .g = 0, .b = 130 }, // Indigo
            .{ .r = 0, .g = 0, .b = 255 }, // Blue
            .{ .r = 0, .g = 255, .b = 0 }, // Green
            .{ .r = 255, .g = 255, .b = 0 }, // Yellow
            .{ .r = 255, .g = 127, .b = 0 }, // Orange
            .{ .r = 255, .g = 0, .b = 0 }, // Red
        };

        // Send LED packets in batches of 15
        var batch: [15]protocol.DirectLed = undefined;
        var batch_idx: usize = 0;
        var packets_sent: usize = 0;

        for (0..num_leds) |i| {
            const t: f32 = if (num_leds <= 1) 0.0 else @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(num_leds - 1));
            const c = lerpGradient(&stops, t);

            batch[batch_idx] = .{ .id = @intCast(i), .color = c };
            batch_idx += 1;

            if (batch_idx == 15 or i == num_leds - 1) {
                const pkt = protocol.tuf.directLeds(batch[0..batch_idx]);
                self.clearResponses();
                self.device.writeRetry(&pkt) catch return ControllerError.DeviceCommunicationFailed;
                // Read ACK
                var buf: [64]u8 = undefined;
                _ = self.device.read(&buf, 100) catch {};
                packets_sent += 1;
                batch_idx = 0;
            }
        }

        writer.print("  Sent {d} packets for {d} LEDs\n", .{ packets_sent, num_leds }) catch {};

        // Try apply/save (50 55)
        {
            self.clearResponses();
            const apply_pkt = protocol.tuf.applyChanges();
            self.device.writeRetry(&apply_pkt) catch {};
            var buf: [64]u8 = undefined;
            const n = self.device.read(&buf, 500) catch 0;
            if (n > 0) {
                writer.print("  Apply response: ", .{}) catch {};
                for (buf[0..@min(n, 8)]) |b| {
                    writer.print("{x:0>2} ", .{b}) catch {};
                }
                writer.print("\n", .{}) catch {};
            }
        }
    }
};

fn lerpGradient(stops: []const RGB, t: f32) RGB {
    if (t <= 0.0) return stops[0];
    if (t >= 1.0) return stops[stops.len - 1];

    const segments: f32 = @floatFromInt(stops.len - 1);
    const scaled = t * segments;
    const idx: usize = @intFromFloat(scaled);
    const frac = scaled - @as(f32, @floatFromInt(idx));

    if (idx >= stops.len - 1) return stops[stops.len - 1];

    return RGB{
        .r = lerpU8(stops[idx].r, stops[idx + 1].r, frac),
        .g = lerpU8(stops[idx].g, stops[idx + 1].g, frac),
        .b = lerpU8(stops[idx].b, stops[idx + 1].b, frac),
    };
}

fn lerpU8(a: u8, b: u8, t: f32) u8 {
    const fa: f32 = @floatFromInt(a);
    const fb: f32 = @floatFromInt(b);
    const result = fa + (fb - fa) * t;
    return @intFromFloat(@max(0.0, @min(255.0, result)));
}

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
