const std = @import("std");

const Tokens = struct {
    data: []const u8,
    position: usize = 0,

    fn next(self: *Tokens) ?[]const u8 {
        while (self.position < self.data.len) {
            const ch = self.data[self.position];
            if (std.ascii.isWhitespace(ch)) {
                self.position += 1;
            } else if (ch == '#') {
                while (self.position < self.data.len and self.data[self.position] != '\n' and self.data[self.position] != '\r')
                    self.position += 1;
            } else break;
        }
        if (self.position == self.data.len) return null;
        const start = self.position;
        while (self.position < self.data.len and !std.ascii.isWhitespace(self.data[self.position]) and self.data[self.position] != '#')
            self.position += 1;
        return self.data[start..self.position];
    }
};

const Image = struct {
    width: usize,
    height: usize,
    maximum: u8,
    pixels: []u8,
};

fn integer(tokens: *Tokens) !usize {
    const token = tokens.next() orelse return error.MissingToken;
    if (token.len == 0) return error.InvalidInteger;
    for (token) |ch| if (!std.ascii.isDigit(ch)) return error.InvalidInteger;
    return std.fmt.parseInt(usize, token, 10) catch error.InvalidInteger;
}

fn parseP2(allocator: std.mem.Allocator, bytes: []const u8) !Image {
    var tokens = Tokens{ .data = bytes };
    const magic = tokens.next() orelse return error.MissingMagic;
    if (!std.mem.eql(u8, magic, "P2")) return error.ExpectedP2;
    const width = try integer(&tokens);
    const height = try integer(&tokens);
    if (width == 0 or height == 0) return error.InvalidDimensions;
    const maximum = try integer(&tokens);
    if (maximum == 0 or maximum > 255) return error.MaxvalMustBeFrom1To255;
    const count = std.math.mul(usize, width, height) catch return error.DimensionsOverflow;
    if (count > bytes.len) return error.NotEnoughPixels;
    const pixels = try allocator.alloc(u8, count);
    errdefer allocator.free(pixels);
    for (pixels) |*pixel| {
        const value = try integer(&tokens);
        if (value > maximum) return error.PixelOutOfRange;
        pixel.* = @intCast(value);
    }
    if (tokens.next() != null) return error.TooManyPixels;
    return .{ .width = width, .height = height, .maximum = @intCast(maximum), .pixels = pixels };
}

fn saveP5(allocator: std.mem.Allocator, path: []const u8, image: Image) !void {
    const header = try std.fmt.allocPrint(allocator, "P5\n{d} {d}\n{d}\n", .{ image.width, image.height, image.maximum });
    defer allocator.free(header);
    var file = try std.fs.cwd().createFile(path, .{ .exclusive = true });
    var saved = false;
    defer {
        file.close();
        if (!saved) std.fs.cwd().deleteFile(path) catch {};
    }
    try file.writeAll(header);
    try file.writeAll(image.pixels);
    try file.sync();
    saved = true;
}

fn run(allocator: std.mem.Allocator) !void {
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);
    if (args.len == 2 and std.mem.eql(u8, args[1], "--help")) {
        try std.io.getStdOut().writer().writeAll("Usage: pgm.exe <input.pgm> <output.pgm>\n");
        return;
    }
    if (args.len != 3) return error.ExpectedInputAndOutputPaths;
    const input = try std.fs.cwd().openFile(args[1], .{});
    const data = input.readToEndAlloc(allocator, std.math.maxInt(usize)) catch |err| {
        input.close();
        return err;
    };
    input.close();
    defer allocator.free(data);
    const image = try parseP2(allocator, data);
    defer allocator.free(image.pixels);
    try saveP5(allocator, args[2], image);
    try std.io.getStdOut().writer().print("Saved: {s}; {d} x {d}; maxval: {d}; raster bytes: {d}\n", .{ args[2], image.width, image.height, image.maximum, image.pixels.len });
}

pub fn main() void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    run(arena.allocator()) catch |err| {
        std.io.getStdErr().writer().print("Error: {s}\n", .{@errorName(err)}) catch {};
        std.process.exit(2);
    };
}
