const std = @import("std");

pub const Entry = struct {
    line: usize,
    label: []const u8,
};

pub fn extract(allocator: std.mem.Allocator, text: []const u8) !std.ArrayList(Entry) {
    var out: std.ArrayList(Entry) = .{};
    var lines = std.mem.splitScalar(u8, text, '\n');
    var line_no: usize = 1;
    while (lines.next()) |line| : (line_no += 1) {
        const trimmed = std.mem.trim(u8, line, " \t");
        if (trimmed.len == 0) continue;
        if (std.mem.startsWith(u8, trimmed, "pub fn ") or
            std.mem.startsWith(u8, trimmed, "fn ") or
            std.mem.startsWith(u8, trimmed, "const ") or
            std.mem.startsWith(u8, trimmed, "var "))
        {
            try out.append(allocator, .{
                .line = line_no,
                .label = try std.fmt.allocPrint(allocator, "{d}: {s}", .{ line_no, trimmed }),
            });
        }
    }
    return out;
}

pub fn deinitEntries(allocator: std.mem.Allocator, items: *std.ArrayList(Entry)) void {
    for (items.items) |item| allocator.free(item.label);
    items.deinit(allocator);
    items.* = .{};
}
