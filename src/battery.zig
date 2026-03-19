const std = @import("std");
const hidraw = @import("hidraw.zig");
const protocol = @import("protocol.zig");

pub const BatteryStatus = struct {
    level: u8, // 0-100 percent
    charging: bool,
    raw_response: [64]u8,
    raw_len: usize,
};

pub const BatteryError = error{
    UnsupportedProtocol,
    QueryFailed,
    InvalidResponse,
};

/// Query battery status from the keyboard.
pub fn queryBattery(
    device: *hidraw.HidrawDevice,
    variant: protocol.ProtocolVariant,
) BatteryError!BatteryStatus {
    if (variant != .tuf) return BatteryError.UnsupportedProtocol;

    const pkt = protocol.tuf.batteryQuery();
    device.writeRetry(&pkt) catch return BatteryError.QueryFailed;

    var buf: [64]u8 = @splat(0);
    const n = device.read(&buf, 2000) catch return BatteryError.QueryFailed;

    if (n < 4) return BatteryError.InvalidResponse;

    // Response format: [0x12, 0x07, ...data...]
    // Bytes 0-1 are command echo. Data layout is speculative.
    // buf[4] observed as 0x01 when wired — may be power source or battery presence.
    return BatteryStatus{
        .level = buf[2],
        .charging = buf[4] != 0,
        .raw_response = buf,
        .raw_len = n,
    };
}

/// Print battery status to writer.
pub fn printBatteryStatus(status: BatteryStatus, writer: anytype) !void {
    if (status.level > 0) {
        try writer.print("Battery: {d}%", .{status.level});
        if (status.charging) {
            try writer.print(" (charging)", .{});
        }
        try writer.print("\n", .{});
    } else {
        try writer.writeAll("Battery level: unknown (wired mode or unsupported query)\n");
    }

    // Print raw response for debugging (battery protocol is speculative)
    try writer.print("Raw response ({d} bytes): ", .{status.raw_len});
    for (status.raw_response[0..status.raw_len]) |b| {
        try writer.print("{x:0>2} ", .{b});
    }
    try writer.print("\n", .{});
}
