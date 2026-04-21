const std = @import("std");

pub const Match = struct {
    path: []u8,
    line: usize,
    column: usize,
    preview: []u8,

    pub fn deinit(self: *Match, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
        allocator.free(self.preview);
    }
};

pub fn collectProjectFiles(allocator: std.mem.Allocator, root: []const u8) !std.ArrayList([]const u8) {
    var files: std.ArrayList([]const u8) = .{};
    try walk(allocator, &files, root, root);
    std.mem.sort([]const u8, files.items, {}, struct {
        fn lessThan(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.ascii.lessThanIgnoreCase(lhs, rhs);
        }
    }.lessThan);
    return files;
}

pub fn collectTextMatches(allocator: std.mem.Allocator, root: []const u8, query: []const u8, max_results: usize) !std.ArrayList(Match) {
    var matches: std.ArrayList(Match) = .{};
    if (std.mem.trim(u8, query, " \t").len == 0) return matches;

    var files = try collectProjectFiles(allocator, root);
    defer {
        for (files.items) |file| allocator.free(file);
        files.deinit(allocator);
    }

    for (files.items) |path| {
        if (matches.items.len >= max_results) break;
        const full_path = try std.fs.path.join(allocator, &.{ root, path });
        defer allocator.free(full_path);
        const content = std.fs.cwd().readFileAlloc(allocator, full_path, 1024 * 1024) catch continue;
        defer allocator.free(content);

        var lines = std.mem.splitScalar(u8, content, '\n');
        var line_no: usize = 1;
        while (lines.next()) |line| : (line_no += 1) {
            if (matches.items.len >= max_results) break;
            if (indexOfIgnoreCase(line, query)) |column| {
                try matches.append(allocator, .{
                    .path = try allocator.dupe(u8, path),
                    .line = line_no,
                    .column = column + 1,
                    .preview = try allocator.dupe(u8, std.mem.trim(u8, line, " \t")),
                });
            }
        }
    }

    return matches;
}

pub fn deinitMatches(allocator: std.mem.Allocator, matches: *std.ArrayList(Match)) void {
    for (matches.items) |*match| match.deinit(allocator);
    matches.deinit(allocator);
    matches.* = .{};
}

pub fn collectRecentProjects(allocator: std.mem.Allocator, root: []const u8) !std.ArrayList([]const u8) {
    var projects: std.ArrayList([]const u8) = .{};
    try appendUniquePath(allocator, &projects, root);

    const parent = std.fs.path.dirname(root) orelse return projects;
    var dir = try std.fs.openDirAbsolute(parent, .{ .iterate = true });
    defer dir.close();

    var iter = dir.iterate();
    while (try iter.next()) |entry| {
        if (entry.kind != .directory) continue;
        const abs = try std.fs.path.join(allocator, &.{ parent, entry.name });
        defer allocator.free(abs);
        if (std.mem.eql(u8, abs, root)) continue;
        if (isProjectDir(abs)) {
            try appendUniquePath(allocator, &projects, abs);
            if (projects.items.len >= 8) break;
        }
    }

    return projects;
}

fn isProjectDir(path: []const u8) bool {
    var dir = std.fs.openDirAbsolute(path, .{}) catch return false;
    defer dir.close();
    dir.access("build.zig", .{}) catch {
        dir.access(".git", .{}) catch return false;
    };
    return true;
}

pub fn appendUniquePath(allocator: std.mem.Allocator, items: *std.ArrayList([]const u8), path: []const u8) !void {
    for (items.items) |item| {
        if (std.mem.eql(u8, item, path)) return;
    }
    try items.append(allocator, try allocator.dupe(u8, path));
}

fn indexOfIgnoreCase(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0 or haystack.len < needle.len) return null;
    var start: usize = 0;
    while (start + needle.len <= haystack.len) : (start += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[start .. start + needle.len], needle)) return start;
    }
    return null;
}

test "collect text matches finds query in source" {
    const source_root = try std.fs.cwd().realpathAlloc(std.testing.allocator, "src");
    defer std.testing.allocator.free(source_root);
    var matches = try collectTextMatches(std.testing.allocator, source_root, "workspace", 10);
    defer deinitMatches(std.testing.allocator, &matches);
    try std.testing.expect(matches.items.len > 0);
}

fn walk(allocator: std.mem.Allocator, out: *std.ArrayList([]const u8), root: []const u8, dir_path: []const u8) !void {
    var dir = try std.fs.openDirAbsolute(dir_path, .{ .iterate = true });
    defer dir.close();

    var iter = dir.iterate();
    while (try iter.next()) |entry| {
        if (std.mem.eql(u8, entry.name, ".zig-cache") or std.mem.eql(u8, entry.name, "zig-out") or std.mem.eql(u8, entry.name, ".git")) continue;
        const abs = try std.fs.path.join(allocator, &.{ dir_path, entry.name });
        defer allocator.free(abs);
        if (entry.kind == .directory) {
            try walk(allocator, out, root, abs);
        } else {
            const rel = try std.fs.path.relative(allocator, root, abs);
            try out.append(allocator, rel);
        }
    }
}
