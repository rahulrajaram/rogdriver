const std = @import("std");
const device = @import("device.zig");
const hidraw = @import("hidraw.zig");
const protocol = @import("protocol.zig");
const rgb = @import("rgb.zig");
const battery = @import("battery.zig");
const color = @import("color.zig");

const usage =
    \\rogdriver — ASUS ROG Falchion RX Low Profile keyboard driver
    \\
    \\Usage: rogdriver <command> [options]
    \\
    \\Commands:
    \\  static <color>              Static color (hex: ff0000, or name: red)
    \\  breathing <color> [speed]   Breathing effect (slow/medium/fast)
    \\  cycle [speed]               Color cycle (rainbow spectrum)
    \\  reactive <color> [speed]    Reactive on keypress
    \\  starry <color> [speed]      Starry night effect
    \\  raindrop <color> [speed]    Rain drop effect
    \\  gradient [num_leds]         VIBGYOR gradient via direct mode (experimental)
    \\  brightness <0-4>            Brightness level (0=off, 4=max)
    \\  battery                     Query battery status
    \\  identify                    Print device info + protocol variant
    \\  probe                       Detect and print protocol variant
    \\  raw <hex-bytes>             Send raw HID report
    \\
    \\Colors: hex (ff0000, #ff0000) or named (red, blue, green, yellow, etc.)
    \\Speed:  slow, medium, fast (default: medium)
    \\
;

pub fn main() !void {
    const stdout = std.io.getStdOut().writer();
    const stderr = std.io.getStdErr().writer();

    var args = std.process.args();
    _ = args.skip(); // program name

    const command = args.next() orelse {
        try stdout.writeAll(usage);
        return;
    };

    if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "--help") or std.mem.eql(u8, command, "-h")) {
        try stdout.writeAll(usage);
        return;
    }

    if (std.mem.eql(u8, command, "identify")) {
        return cmdIdentify(stdout, stderr);
    }

    if (std.mem.eql(u8, command, "probe")) {
        return cmdProbe(stdout, stderr);
    }

    if (std.mem.eql(u8, command, "battery")) {
        return cmdBattery(stdout, stderr);
    }

    if (std.mem.eql(u8, command, "static")) {
        const color_arg = args.next() orelse {
            try stderr.writeAll("Error: 'static' requires a color argument.\n");
            try stderr.writeAll("  Example: rogdriver static ff0000\n");
            return;
        };
        return cmdStatic(stdout, stderr, color_arg);
    }

    if (std.mem.eql(u8, command, "breathing")) {
        const color_arg = args.next() orelse {
            try stderr.writeAll("Error: 'breathing' requires a color argument.\n");
            return;
        };
        const speed = parseSpeedArg(&args);
        return cmdBreathing(stdout, stderr, color_arg, speed);
    }

    if (std.mem.eql(u8, command, "cycle")) {
        const speed = parseSpeedArg(&args);
        return cmdCycle(stdout, stderr, speed);
    }

    if (std.mem.eql(u8, command, "reactive")) {
        const color_arg = args.next() orelse {
            try stderr.writeAll("Error: 'reactive' requires a color argument.\n");
            return;
        };
        const speed = parseSpeedArg(&args);
        return cmdReactive(stdout, stderr, color_arg, speed);
    }

    if (std.mem.eql(u8, command, "starry")) {
        const color_arg = args.next() orelse {
            try stderr.writeAll("Error: 'starry' requires a color argument.\n");
            return;
        };
        const speed = parseSpeedArg(&args);
        return cmdStarry(stdout, stderr, color_arg, speed);
    }

    if (std.mem.eql(u8, command, "raindrop")) {
        const color_arg = args.next() orelse {
            try stderr.writeAll("Error: 'raindrop' requires a color argument.\n");
            return;
        };
        const speed = parseSpeedArg(&args);
        return cmdRaindrop(stdout, stderr, color_arg, speed);
    }

    if (std.mem.eql(u8, command, "gradient")) {
        const num_leds: u16 = if (args.next()) |n|
            std.fmt.parseInt(u16, n, 10) catch 229
        else
            229;
        return cmdGradient(stdout, stderr, num_leds);
    }

    if (std.mem.eql(u8, command, "brightness")) {
        const level_arg = args.next() orelse {
            try stderr.writeAll("Error: 'brightness' requires a level (0-4).\n");
            return;
        };
        return cmdBrightness(stdout, stderr, level_arg);
    }

    if (std.mem.eql(u8, command, "raw")) {
        return cmdRaw(stdout, stderr, &args);
    }

    if (std.mem.eql(u8, command, "rawfeat")) {
        return cmdRawFeature(stdout, stderr, &args);
    }

    try stderr.print("Unknown command: {s}\n", .{command});
    try stderr.writeAll(usage);
}

// ============================================================
// Command implementations
// ============================================================

fn cmdIdentify(stdout: anytype, stderr: anytype) void {
    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    dev.formatInfo(stdout) catch {};

    const ctrl = rgb.Controller.init(&dev);
    stdout.print("  Protocol: {s}\n", .{@tagName(ctrl.variant)}) catch {};
}

fn cmdProbe(stdout: anytype, stderr: anytype) void {
    // List all hidraw devices first
    stdout.writeAll("Scanning hidraw devices...\n") catch {};
    device.listAllDevices(stdout) catch {};
    stdout.writeAll("\n") catch {};

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    stdout.print("Protocol variant: {s}\n", .{@tagName(ctrl.variant)}) catch {};

    if (ctrl.variant == .unknown) {
        stdout.writeAll("Neither TUF nor Aura protocol detected.\n") catch {};
        stdout.writeAll("Use 'rogdriver raw <hex-bytes>' to explore manually.\n") catch {};
    }
}

fn cmdBattery(stdout: anytype, stderr: anytype) void {
    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);

    const status = battery.queryBattery(&dev, ctrl.variant) catch |err| {
        stderr.print("Battery query failed: {s}\n", .{@errorName(err)}) catch {};
        stderr.writeAll("Note: Battery protocol is speculative and may need adjustment.\n") catch {};
        return;
    };

    battery.printBatteryStatus(status, stdout) catch {};
}

fn cmdStatic(stdout: anytype, stderr: anytype, color_arg: []const u8) void {
    const c = color.parseColor(color_arg) catch {
        stderr.print("Invalid color: '{s}'\n", .{color_arg}) catch {};
        stderr.writeAll("Use hex (ff0000) or name (red, blue, green, etc.)\n") catch {};
        return;
    };

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setStatic(c) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set static color: #{x:0>2}{x:0>2}{x:0>2}\n", .{ c.r, c.g, c.b }) catch {};
}

fn cmdBreathing(stdout: anytype, stderr: anytype, color_arg: []const u8, speed: protocol.Speed) void {
    const c = color.parseColor(color_arg) catch {
        stderr.print("Invalid color: '{s}'\n", .{color_arg}) catch {};
        return;
    };

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setBreathing(c, speed) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set breathing: #{x:0>2}{x:0>2}{x:0>2} speed={s}\n", .{ c.r, c.g, c.b, @tagName(speed) }) catch {};
}

fn cmdCycle(stdout: anytype, stderr: anytype, speed: protocol.Speed) void {
    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setColorCycle(speed) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set color cycle: speed={s}\n", .{@tagName(speed)}) catch {};
}

fn cmdStarry(stdout: anytype, stderr: anytype, color_arg: []const u8, speed: protocol.Speed) void {
    const c = color.parseColor(color_arg) catch {
        stderr.print("Invalid color: '{s}'\n", .{color_arg}) catch {};
        return;
    };

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setStarryNight(c, speed) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set starry night: #{x:0>2}{x:0>2}{x:0>2} speed={s}\n", .{ c.r, c.g, c.b, @tagName(speed) }) catch {};
}

fn cmdRaindrop(stdout: anytype, stderr: anytype, color_arg: []const u8, speed: protocol.Speed) void {
    const c = color.parseColor(color_arg) catch {
        stderr.print("Invalid color: '{s}'\n", .{color_arg}) catch {};
        return;
    };

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setRainDrop(c, speed) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set rain drop: #{x:0>2}{x:0>2}{x:0>2} speed={s}\n", .{ c.r, c.g, c.b, @tagName(speed) }) catch {};
}

fn cmdGradient(stdout: anytype, stderr: anytype, num_leds: u16) void {
    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    stdout.print("Attempting VIBGYOR gradient on {d} LEDs (direct mode)...\n", .{num_leds}) catch {};
    ctrl.setRainbowDirect(num_leds, stdout) catch |err| {
        printControllerError(stderr, err);
        return;
    };
    stdout.writeAll("Done. If no color change, direct mode may not render on this firmware.\n") catch {};
}

fn cmdReactive(stdout: anytype, stderr: anytype, color_arg: []const u8, speed: protocol.Speed) void {
    const c = color.parseColor(color_arg) catch {
        stderr.print("Invalid color: '{s}'\n", .{color_arg}) catch {};
        return;
    };

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setReactive(c, speed) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set reactive: #{x:0>2}{x:0>2}{x:0>2} speed={s}\n", .{ c.r, c.g, c.b, @tagName(speed) }) catch {};
}

fn cmdBrightness(stdout: anytype, stderr: anytype, level_arg: []const u8) void {
    const level_int = std.fmt.parseInt(u8, level_arg, 10) catch {
        stderr.print("Invalid brightness level: '{s}' (expected 0-3)\n", .{level_arg}) catch {};
        return;
    };

    if (level_int > 4) {
        stderr.writeAll("Brightness must be 0-4.\n") catch {};
        return;
    }

    const level = protocol.Brightness.fromInt(level_int);

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    const ctrl = rgb.Controller.init(&dev);
    ctrl.setBrightness(level) catch |err| {
        printControllerError(stderr, err);
        return;
    };

    stdout.print("Set brightness: {d}\n", .{level_int}) catch {};
}

fn cmdRaw(stdout: anytype, stderr: anytype, args: *std.process.ArgIterator) void {
    // Collect remaining args as hex bytes
    var hex_args: [64][]const u8 = undefined;
    var count: usize = 0;
    while (args.next()) |arg| {
        if (count >= 64) break;
        hex_args[count] = arg;
        count += 1;
    }

    if (count == 0) {
        stderr.writeAll("Error: 'raw' requires hex bytes.\n") catch {};
        stderr.writeAll("  Example: rogdriver raw 5d b3 00 00 ff 00 00\n") catch {};
        return;
    }

    const pkt = protocol.buildRawPacket(hex_args[0..count]) orelse {
        stderr.writeAll("Error: invalid hex bytes.\n") catch {};
        return;
    };

    const send_len = protocol.rawPacketLen(hex_args[0..count]);

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    // Print what we're sending
    stdout.print("Sending {d} bytes: ", .{send_len}) catch {};
    for (pkt[0..send_len]) |b| {
        stdout.print("{x:0>2} ", .{b}) catch {};
    }
    stdout.writeAll("\n") catch {};

    // Send full 64-byte packet (HID reports are fixed-size, no report ID)
    dev.writeRetry(&pkt) catch {
        stderr.writeAll("Write failed.\n") catch {};
        return;
    };

    // Try to read response
    var response: [64]u8 = undefined;
    const n = dev.read(&response, 2000) catch {
        stdout.writeAll("No response (timeout).\n") catch {};
        return;
    };

    stdout.print("Response ({d} bytes): ", .{n}) catch {};
    for (response[0..n]) |b| {
        stdout.print("{x:0>2} ", .{b}) catch {};
    }
    stdout.writeAll("\n") catch {};
}

fn cmdRawFeature(stdout: anytype, stderr: anytype, args: *std.process.ArgIterator) void {
    var hex_args: [64][]const u8 = undefined;
    var count: usize = 0;
    while (args.next()) |arg| {
        if (count >= 64) break;
        hex_args[count] = arg;
        count += 1;
    }

    if (count == 0) {
        stderr.writeAll("Error: 'rawfeat' requires hex bytes.\n") catch {};
        return;
    }

    const pkt = protocol.buildRawPacket(hex_args[0..count]) orelse {
        stderr.writeAll("Error: invalid hex bytes.\n") catch {};
        return;
    };

    const send_len = protocol.rawPacketLen(hex_args[0..count]);

    var dev = openTargetDevice(stderr) orelse return;
    defer dev.close();

    stdout.print("Sending feature report ({d} bytes): ", .{send_len}) catch {};
    for (pkt[0..send_len]) |b| {
        stdout.print("{x:0>2} ", .{b}) catch {};
    }
    stdout.writeAll("\n") catch {};

    dev.sendFeatureReport(&pkt) catch {
        stderr.writeAll("Feature report send failed (ioctl error).\n") catch {};
        return;
    };
    stdout.writeAll("Feature report sent OK.\n") catch {};

    // Try to read response
    var response: [64]u8 = undefined;
    const n = dev.read(&response, 2000) catch {
        stdout.writeAll("No response (timeout).\n") catch {};
        return;
    };

    stdout.print("Response ({d} bytes): ", .{n}) catch {};
    for (response[0..n]) |b| {
        stdout.print("{x:0>2} ", .{b}) catch {};
    }
    stdout.writeAll("\n") catch {};
}

// ============================================================
// Helpers
// ============================================================

fn openTargetDevice(stderr: anytype) ?hidraw.HidrawDevice {
    const info = device.findDevice() catch |err| {
        switch (err) {
            error.DeviceNotFound => {
                stderr.writeAll(
                    \\Device not found (VID:0b05 PID:1b04, Interface 1).
                    \\
                    \\Check:
                    \\  1. Keyboard is connected via USB (not Bluetooth)
                    \\  2. Run: ls /dev/hidraw*
                    \\  3. Run: rogdriver probe (to scan all devices)
                    \\
                ) catch {};
            },
            error.SysfsError => {
                stderr.writeAll("Cannot read /sys/class/hidraw/. Is sysfs mounted?\n") catch {};
            },
        }
        return null;
    };

    return hidraw.HidrawDevice.open(info.getPath()) catch |err| {
        switch (err) {
            error.AccessDenied => {
                stderr.print(
                    \\Access denied to {s}.
                    \\
                    \\Install the udev rule for non-root access:
                    \\  sudo cp udev/99-rogfalchion.rules /etc/udev/rules.d/
                    \\  sudo udevadm control --reload-rules
                    \\  sudo udevadm trigger
                    \\
                    \\Or run with sudo (not recommended).
                    \\
                , .{info.getPath()}) catch {};
            },
            error.DeviceNotFound => {
                stderr.print("Device {s} disappeared.\n", .{info.getPath()}) catch {};
            },
            else => {
                stderr.print("Failed to open {s}.\n", .{info.getPath()}) catch {};
            },
        }
        return null;
    };
}

fn parseSpeedArg(args: *std.process.ArgIterator) protocol.Speed {
    const arg = args.next() orelse return .medium;
    return protocol.Speed.fromString(arg) orelse .medium;
}

fn printControllerError(stderr: anytype, err: anyerror) void {
    switch (err) {
        error.UnsupportedProtocol => {
            stderr.writeAll(
                \\Protocol not detected. The keyboard didn't respond to known commands.
                \\Use 'rogdriver raw <hex-bytes>' to explore the protocol manually.
                \\
            ) catch {};
        },
        error.DeviceCommunicationFailed => {
            stderr.writeAll("Communication with keyboard failed.\n") catch {};
        },
        else => {
            stderr.print("Error: {s}\n", .{@errorName(err)}) catch {};
        },
    }
}

// Pull in tests from other modules
test {
    _ = @import("color.zig");
}
