const std = @import("std");
const color = @import("color.zig");
const RGB = color.RGB;

/// Packet size: 64 bytes (no report ID — this device's HID descriptor
/// has no Report ID field, so hidraw expects raw 64-byte writes).
pub const PACKET_LEN = 64;

/// ASUS keyboard protocol variant.
pub const ProtocolVariant = enum {
    /// TUF Keyboard protocol (0x51 0x2C prefix, 64-byte packets, no report ID).
    /// Confirmed working on ROG Falchion RX LP (PID 0x1B04).
    tuf,
    /// Unknown — device did not respond to probe.
    unknown,
};

/// RGB lighting mode. Confirmed supported on PID 0x1B04 firmware.
/// Modes 0x04 (wave), 0x05 (ripple), 0x07 (quicksand) return NACK.
pub const Mode = enum(u8) {
    static = 0x00,
    breathing = 0x01,
    color_cycle = 0x02,
    reactive = 0x03,
    starry_night = 0x06,
    rain_drop = 0x09,
    direct = 0x0F,
};

/// Effect speed. Higher value = slower on this firmware (confirmed via testing).
pub const Speed = enum(u8) {
    slow = 0xFF,
    medium = 0x80,
    fast = 0x01,

    pub fn fromString(s: []const u8) ?Speed {
        const map = [_]struct { name: []const u8, val: Speed }{
            .{ .name = "slow", .val = .slow },
            .{ .name = "medium", .val = .medium },
            .{ .name = "fast", .val = .fast },
        };
        for (map) |entry| {
            if (std.mem.eql(u8, s, entry.name)) return entry.val;
        }
        return null;
    }
};

/// Brightness level (0-100 percentage, mapped to 0x00-0x64).
pub const Brightness = enum(u8) {
    off = 0x00,
    low = 0x19, // 25%
    medium = 0x32, // 50%
    high = 0x4B, // 75%
    max = 0x64, // 100%

    pub fn fromInt(level: u8) Brightness {
        return switch (level) {
            0 => .off,
            1 => .low,
            2 => .medium,
            3 => .high,
            else => .max,
        };
    }
};

// ============================================================
// TUF Protocol — 64-byte HID reports (no report ID)
//
// Packet layout for set-mode (from OpenRGB AsusAuraTUFKeyboardController):
//   [0] = 0x51         command prefix
//   [1] = 0x2C         sub-command: set mode
//   [2] = mode         mode ID (0x00=static, 0x01=breathing, etc.)
//   [3] = 0x00         fixed zero
//   [4] = speed        effect speed
//   [5] = brightness   0-100 (0x00-0x64)
//   [6] = color_mode   0=specific, 1=random
//   [7] = direction    direction code
//   [8] = 0x02         per-LED keyboard flag
//   [9] = R            red
//  [10] = G            green
//  [11] = B            blue
//
// Note: OpenRGB sends 65-byte packets with byte[0]=0x00 (report ID).
// This device has no report ID, so we shift everything left by 1 byte.
// ============================================================

pub const tuf = struct {
    /// Build a version query packet (0x12 0x00).
    pub fn versionQuery() [PACKET_LEN]u8 {
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0x12;
        return pkt;
    }

    /// Build a set-mode packet for per-LED keyboards.
    /// color_mode: 0=specific color, 1=random/rainbow
    pub fn setMode(mode: Mode, c: RGB, speed: Speed, brightness: Brightness, color_mode: u8) [PACKET_LEN]u8 {
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0x51; // command prefix
        pkt[1] = 0x2C; // sub-command: set mode
        pkt[2] = @intFromEnum(mode); // mode
        pkt[3] = 0x00; // fixed zero
        pkt[4] = @intFromEnum(speed); // speed
        pkt[5] = @intFromEnum(brightness); // brightness (0-100)
        pkt[6] = color_mode; // 0=specific, 1=random/rainbow
        pkt[7] = 0x00; // direction
        pkt[8] = 0x02; // per-LED keyboard flag
        pkt[9] = c.r;
        pkt[10] = c.g;
        pkt[11] = c.b;
        return pkt;
    }

    /// Build a save/apply packet (0x50 0x55).
    pub fn applyChanges() [PACKET_LEN]u8 {
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0x50;
        pkt[1] = 0x55;
        return pkt;
    }

    /// Build a set-mode packet with brightness only (keeps current mode).
    pub fn setBrightness(level: Brightness) [PACKET_LEN]u8 {
        // Re-send current mode as static with new brightness.
        // A brightness-only command doesn't exist in TUF protocol;
        // we set static black with the desired brightness.
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0x51;
        pkt[1] = 0x2C;
        pkt[2] = 0x08; // "current" mode — keeps active effect, changes brightness
        pkt[3] = 0x00;
        pkt[4] = 0x00;
        pkt[5] = @intFromEnum(level);
        pkt[6] = 0x00;
        pkt[7] = 0x00;
        pkt[8] = 0x02;
        return pkt;
    }

    /// Build a battery query packet (0x12 0x07).
    pub fn batteryQuery() [PACKET_LEN]u8 {
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0x12;
        pkt[1] = 0x07;
        return pkt;
    }

    /// Build a layout query packet (0x12 0x12).
    pub fn layoutQuery() [PACKET_LEN]u8 {
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0x12;
        pkt[1] = 0x12;
        return pkt;
    }

    /// Build a direct-mode LED update packet.
    /// Up to 15 LEDs per packet: [0xC0, 0x81, count, 0x00, led_id, R, G, B, ...]
    pub fn directLeds(leds: []const DirectLed) [PACKET_LEN]u8 {
        var pkt: [PACKET_LEN]u8 = @splat(0);
        pkt[0] = 0xC0;
        pkt[1] = 0x81;
        const count: u8 = @intCast(@min(leds.len, 15));
        pkt[2] = count;
        pkt[3] = 0x00;
        for (0..count) |i| {
            const off = 4 + i * 4;
            pkt[off] = leds[i].id;
            pkt[off + 1] = leds[i].color.r;
            pkt[off + 2] = leds[i].color.g;
            pkt[off + 3] = leds[i].color.b;
        }
        return pkt;
    }
};

pub const DirectLed = struct {
    id: u8,
    color: RGB,
};

/// Build a raw packet from user-supplied hex bytes (zero-padded to 64 bytes).
pub fn buildRawPacket(hex_args: []const []const u8) ?[PACKET_LEN]u8 {
    var pkt: [PACKET_LEN]u8 = @splat(0);
    var i: usize = 0;
    for (hex_args) |arg| {
        if (i >= PACKET_LEN) break;
        pkt[i] = std.fmt.parseInt(u8, arg, 16) catch return null;
        i += 1;
    }
    if (i == 0) return null;
    return pkt;
}

/// Return the number of valid hex bytes parsed from args (for display).
pub fn rawPacketLen(hex_args: []const []const u8) usize {
    var count: usize = 0;
    for (hex_args) |arg| {
        _ = std.fmt.parseInt(u8, arg, 16) catch break;
        count += 1;
        if (count >= PACKET_LEN) break;
    }
    return count;
}
