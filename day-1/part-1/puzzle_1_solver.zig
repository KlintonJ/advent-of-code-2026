const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // dsa setup
    var nums_and_times_seen = std.AutoHashMap(u16, u16).init(arena);
    try nums_and_times_seen.ensureTotalCapacity(2012);

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day1_inputs.txt",
        .{ .mode = .read_only },
    );
    // 2012 lines = 2012 ints;
    // 3 bytes for int, 1 bytes for line ending
    var nums_data: [8043]u8 = undefined;
    const bytes_read = try file.readPositionalAll(
        io,
        &nums_data,
        0
    );

    if (bytes_read > nums_data.len) {
        std.log.err("Expected less than: {d}, Actual size: {d}\n", .{nums_data.len, bytes_read});
        return error.LargerThanExpected;
    }

    var token_iter = std.mem.tokenizeScalar(u8, &nums_data, '\n');
    while (token_iter.next()) |token| {
        const int = try std.fmt.parseInt(u16, token, 10);

        const result = try nums_and_times_seen.getOrPut(int);
        if (result.found_existing) {
            result.value_ptr.* += 1;
        }
        else {
            result.value_ptr.* = 1;
        }
    }

    var nats_iter = nums_and_times_seen.iterator();
    // {num, times_seen}
    var three_most_frequent = [3][2]u16{
        .{ 0, 0 },
        .{ 0, 0 },
        .{ 0, 0 },
    };

    while (nats_iter.next()) |entry| {
        // num
        const key = entry.key_ptr.*;
        // times seen
        const value = entry.value_ptr.*;

        if (value > three_most_frequent[0][1]) {
            const old_1st_num = three_most_frequent[0][0];
            const old_1st_times  = three_most_frequent[0][1];

            const old_2nd_num = three_most_frequent[1][0];
            const old_2nd_times = three_most_frequent[1][1];

            // est new 1st place
            three_most_frequent[0][0] = key;
            three_most_frequent[0][1] = value;

            // new second is old first
            three_most_frequent[1][0] = old_1st_num;
            three_most_frequent[1][1] = old_1st_times;

            // new third is old second
            three_most_frequent[2][0] = old_2nd_num;
            three_most_frequent[2][1] = old_2nd_times;
        }
        else if (value > three_most_frequent[1][1]) {
            const old_2nd_num = three_most_frequent[1][0];
            const old_2nd_times = three_most_frequent[1][1];

            // est new second
            three_most_frequent[1][0] = key;
            three_most_frequent[1][1] = value;

            // new third is old second
            three_most_frequent[2][0] = old_2nd_num;
            three_most_frequent[2][1] = old_2nd_times;
        }
        else if (value > three_most_frequent[2][1]) {
            // est new third
            three_most_frequent[2][0] = key;
            three_most_frequent[2][1] = value;
        }
    }

    const three_most_frequent_multiplied: u64 =
        @as(u32, three_most_frequent[0][0]) *
        @as(u32, three_most_frequent[1][0]) *
        @as(u32, three_most_frequent[2][0]);

    std.debug.print(
        "The three most frequent ints were: {d}, {d}, and {d}\n",
        .{three_most_frequent[0][0], three_most_frequent[1][0], three_most_frequent[2][0]},
    );
    std.debug.print("Multiply them together and you get: {d}\n", .{three_most_frequent_multiplied});
}
