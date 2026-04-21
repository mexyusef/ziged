const std = @import("std");

pub fn lineFromSymbolLabel(entry: []const u8) ?usize {
    const colon = std.mem.indexOfScalar(u8, entry, ':') orelse return null;
    return std.fmt.parseInt(usize, std.mem.trim(u8, entry[0..colon], " "), 10) catch null;
}

pub const FileLocation = struct {
    path: []const u8,
    line: usize,
    column: usize,
};

pub fn parseFileLocation(entry: []const u8) ?FileLocation {
    const first = std.mem.indexOfScalar(u8, entry, ':') orelse return null;
    const second_offset = std.mem.indexOfScalar(u8, entry[first + 1 ..], ':') orelse return null;
    const second = first + 1 + second_offset;
    const path = entry[0..first];
    const line = std.fmt.parseInt(usize, entry[first + 1 .. second], 10) catch return null;
    const column = std.fmt.parseInt(usize, entry[second + 1 ..], 10) catch return null;
    return .{
        .path = path,
        .line = line,
        .column = column,
    };
}
