const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day8_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    // thought process:
    // seed is a small str that acts as the starting point for
    // the str extension algo;
    //
    // params tell you which letters in the much longer str
    // are the actual password;
    //
    // the algo extends the seed into a longer str, each step
    // taking the str from the prev step as input to produce
    // a new, longer str (step 1 input is the seed);
    //
    // algo:
    // on step each step N (beginning N=1), find the N letters that
    // start from the Nth letter in the str; copy those letters in
    // the **reverse order** to the end of the str;
    //
    // e.g.:
    // - step 1 would use just the 1st letter of the str;
    // - step 2 would use the 2 letters starting w/ the 2nd letter
    //   of the str;
    // - step 3 would use the 3 letters starting from
    //   the 3rd letter in the str;
    // - ...
    //
    // we know the params are what idx the password starts on,
    // and how long the password str is;
    //
    // since we know seed len, password start position,
    // password len, we can calculate the number of
    // algo steps required to get to the password;
    // 
    // also, because the steps are bounded in this way,
    // we can just keep a window (ring buffer) into the
    // full str instead of the full str;
    //
    // S := seed len
    // P := password start pos (1-based)
    // W := password len
    // K := num steps required
    // L = str len after K steps
    //
    // L(K) = S + ((K(K + 1)) / 2)
    //
    // the last password pos we need is given by:
    // T = P + W - 1
    //
    // we need the smallest K for which:
    // S + (K(K + 1) / 2) >= T
    //
    // solving gets us:
    // K = ceil((sqrt(1 + (8 * max(0, T - S))) - 1) / 2)
    //
    // max(0, T - S) lets us handle cases where a seed
    // would contain the entire password range, i.e.,
    // no steps are required;
    //
    // the source range, R, at any step num, N, is given by:
    // R = N .. 2N - 1
    // 
    // therefore, the highest position that will be read is
    // the end of the source rane for the final step K:
    // H := highest pos read
    // H = 2K - 1
    //
    // with the window approach, we don't need to keep the
    // entire theoretical str;
    //
    // we only need the source chars that could still be
    // read by a future step;
    //
    // Q := num of completed steps req for the theoretical
    //      full str to reach or exceed H
    // 
    // after Q steps, the next source range starts at Q + 1;
    //
    // therefore, positions before Q + 1 will never be read
    // again;
    //
    // the buffer only needs to retain positions Q + 1 through H:
    // C := capacity for the window/buffer
    // C = H - Q
    //
    // we can use this capacity from the very beginning bc the
    // source range advances by one position per step, so the
    // window/buffer never needs to retain more than C
    // relavant chars;
    //
    // the password occupies P through T;
    //
    // as chars are generated, we can calc their absolute
    // positions in the theoretical string;
    //
    // if a char falls w/in the pw range, we copy it into
    // the corresponding pw index;

    var seed: ?[]const u8 = null;
    var pw_start: ?usize = null;
    var pw_len: ?usize = null;

    var line_iter = std.mem.tokenizeAny(u8, input[0..], "\n");
    while (line_iter.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        const colon_idx = std.mem.findScalar(u8, line, ':') orelse return error.InvalidLine;

        const key = std.mem.trim(u8, line[0..colon_idx], " \t");
        const value = std.mem.trim(u8, line[colon_idx + 1 ..], " \t");

        if (std.mem.eql(u8, key, "Seed")) {
            seed = value;
        }
        else if (std.mem.find(u8, key, "start")) |_| {
            pw_start = try std.fmt.parseUnsigned(usize, value, 10);
        }
        else if (std.mem.find(u8, line, "length")) |_| {
            pw_len = try std.fmt.parseUnsigned(usize, value, 10);
        }
    }

    if (seed == null or pw_start == null or pw_len == null) return error.MissingSeedOrParams;
    
    const pw_end = pw_start.? + pw_len.? - 1;

    const t = pw_start.? + pw_len.? - 1;

    const delta: usize = if (t > seed.?.len)
        t - seed.?.len
    else
        0;

    const delta_f: f64 = @floatFromInt(delta);

    const k_float = @ceil(
        (@sqrt(1.0 + 8.0 * delta_f) - 1.0) / 2.0,
    );

    const min_k: usize = @intFromFloat(k_float);

    if (min_k == 0) return error.PwIsInSeed;

    const h = 2 * min_k - 1;

    var completed_steps: usize = 0;
    var current_len = seed.?.len;

    while (completed_steps < min_k and current_len < h) {
        current_len += completed_steps + 1;
        completed_steps += 1;
    }

    const c = h - completed_steps;

    var window = try Window(u8).init(arena, c);
    // theoretical str len
    var logical_len = seed.?.len;
    var password = try arena.alloc(u8, pw_len.?);

    for (seed.?, 0..) |char, i| {
        const pos = i + 1;
        
        if (pos <= h) {
            window.push(char);
        }
        
        if (pos >= pw_start.? and pos <= pw_end) {
            password[pos - pw_start.?] = char;
        }
    }
    
    var scratch_n_letters = try arena.alloc(u8, min_k);

    for (1 .. min_k + 1) |n| {
        for (0..n) |i| {
            scratch_n_letters[i] = window.getAt(n + i) orelse return error.MissingSourceChar;
        }

        var in_reverse = std.mem.reverseIterator(scratch_n_letters[0..n]);

        var appended_this_step: usize = 0;

        while (in_reverse.next()) |char| {
            appended_this_step += 1;

            const absolute_pos = logical_len + appended_this_step;

            if (absolute_pos <= h) {
                window.push(char);
            }
            
            if (absolute_pos >= pw_start.? and absolute_pos <= pw_end) {
                password[absolute_pos - pw_start.?] = char;
            }
        }

        logical_len += scratch_n_letters[0..n].len;
    }

    std.debug.print("Password: {s}", .{ password });
}

// ring buffer
fn Window(comptime T: type) type {
    return struct {
        items: []T,
        head: usize = 0, // next write idx
        len: usize = 0,
        first_pos: usize = 1,

        const Self = @This();

        fn init(allocator: Allocator, capacity: usize) !Self {
            std.debug.assert(capacity > 0);
            return .{
                .items = try allocator.alloc(T, capacity),
            };
        }

        fn deinit(self: *Self, allocator: Allocator) void {
            allocator.free(self.items);
            self.* = undefined;
        }

        fn push(self: *Self, item: T) void {
            self.items[self.head] = item;
            self.head = (self.head + 1) % self.items.len;
            if (self.len < self.items.len) {
                self.len += 1;
            }
            else {
                // the oldest item was overwritten
                self.first_pos += 1;
            }
        }

        fn get(self: *const Self, idx: usize) T {
            std.debug.assert(idx < self.len);
            const start = (self.head + self.items.len - self.len) % self.items.len;
            return self.items[(start + idx) % self.items.len];
        }

        fn getAt(self: *const Self, pos: usize) ?T {
            if (pos < self.first_pos) return null;

            const offset = pos - self.first_pos;

            if (offset >= self.len) return null;

            return self.get(offset);
        }
    };
}
