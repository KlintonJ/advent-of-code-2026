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
    // I had to read some AoC subreddit posts/comments to get
    // the idea for this one too lol;
    //
    // p2 requires you to add 100,000,000,000,000 to
    // the pw_start value;
    //
    // my ring buffer idea was great for space optim, but
    // couldn't save me from the runtime;
    //
    // now, we don't generate the string at all, but instead
    // calculate which seed chars each requested position
    // ultimately come from;
    //
    // this is "random access into a recursively defined sequence";
    //
    // S := seed len
    // N := step that generated the char
    // L_N-1 = theoretical string lenght before step N
    //
    //
    // we know:
    // L_N-1 = S + ((N(N - 1)) / 2)
    //
    // step N appends N chars, copied in reverse order from
    // positions:
    // N, N + 1, ..., 2N - 1
    //
    // to find the char at abs pos, P:
    //
    // determine which step generated it; find the smallest N satisfying:
    // 
    // S + ((N(N + 1)) / 2) >= P
    //
    // note that finding N is a search for the smallest step whose resulting
    // theoretical string len reaches P, for which we use binary search over
    // the triangular number sequence to find this step efficiently
    //
    // once we know N, calc the offset w/ in that step's appended block:
    // j = P - L_(N-1) - 1
    //
    // bc the source chars were copied in reverse order, the original position of
    // the char is:
    // P_src = 2N - 1 - j
    //
    // however, P_src might refer to a char that was generated during an earlier
    // step;
    //
    // therefore, we repeat the process:
    // - find the step that generated the current position;
    // - map that position back to it's source position;
    // - repeat until the position falls w/in the original seed;
    //
    // once the position is w/in the seed, we can get the original char directly;
    //
    // we do this for every requested password position;
    
    var seed: ?[]const u8 = null;
    var pw_start_first: ?usize = null;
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
            pw_start_first = try std.fmt.parseUnsigned(usize, value, 10);
        }
        else if (std.mem.find(u8, line, "length")) |_| {
            pw_len = try std.fmt.parseUnsigned(usize, value, 10);
        }
    }

    if (seed == null or pw_start_first == null or pw_len == null) return error.MissingSeedOrParams;

    // p2 requires adding this to the pw_start value
    const pw_start = pw_start_first.? + 100000000000000;

    var password = try arena.alloc(u8, pw_len.?);

    for (0..pw_len.?) |i| {
        const abs_pos = pw_start + i;

        const seed_pos = try resolvePosition(abs_pos, seed.?.len);

        // resolvePosition() returns a 1-base position
        password[i] = seed.?[seed_pos - 1];
    }

    std.debug.print("Password: {s}", .{ password });
}

fn resolvePosition(position: usize, seed_len: usize) !usize {
    if (position == 0 or seed_len == 0) return error.InvalidPosition;

    var pos = position;

    while (pos > seed_len) {
        const delta = pos - seed_len;

        // find the step that generated this pos
        const n = findStep(delta);

        // the theoretical string len before step n:
        // L(n-1) = seed_len + n(n-1)/2

        const n_minus_one: u128 = @intCast(n - 1);

        const prev_added = n_minus_one * (n_minus_one + 1) / 2;

        const prev_len = seed_len + @as(usize, @intCast(prev_added));

        const offset = pos - prev_len - 1;

        std.debug.assert(offset < n);

        // step n copied src pos:
        // n, n+1, ..., 2n-1
        //
        // in reverse order

        const src_end = 2 * n - 1;

        // the original source must have existed before this step
        if (src_end > prev_len) return error.InvalidSourceRange;

        const src_pos = src_end - offset;

        // the src must be earlier in the theoretical string
        if (src_pos >= pos) return error.PositionDidNotDecrease;

        pos = src_pos;
    }

    return pos;
}

fn findStep(delta: usize) usize {
    std.debug.assert(delta > 0);

    var low: usize = 1;
    var high: usize = delta;

    while (low < high) {
        const mid = low + (high - low) / 2;

        if (triangularAtLeast(mid, delta)) {
            high = mid;
        }
        else {
            low = mid + 1;
        }
    }

    return low;
}

fn triangularAtLeast(n: usize, target: usize) bool {
    const n_wide: u128 = @intCast(n);
    const target_wide: u128 = @intCast(target);

    return n_wide * (n_wide + 1) / 2 >= target_wide;
}
