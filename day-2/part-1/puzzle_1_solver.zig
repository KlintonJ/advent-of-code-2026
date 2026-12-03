const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day2_inputs.txt",
        .{ .mode = .read_only },
    );
    var program_data: [1024]u8 = undefined;
    const bytes_read = try file.readPositionalAll(
        io,
        &program_data,
        0
    );

    const base_order = "roygbv";
    var total_moves: usize = 0;
    var last_pos: usize = 1;

    for (0..bytes_read - 1) |i| { // account for '\n'
        const instruction = program_data[i .. i + 1];

        const pos = 1 + @as(usize, std.mem.find(u8, base_order, instruction) orelse {
            std.log.err("Invalid instruction: {s}", .{instruction[0..1]});
            return error.InvalidInstruction;
        });

        // mental model: if starting at "r" and instructions "roygbv"
        // roygbv
        // 123456
        // ^        : pos 1; 1 -> 1 = 6 ttl moves (wrap-around)
        //  ^       : pos 2; 1 -> 2 = 7 ttl moves
        //   ^      : pos 3; 2 -> 3 = 8 ttl moves
        //    ^     : pos 4; 3 -> 4 = 9 ttl moves
        //     ^    : pos 5; 4 -> 5 = 10 ttl moves
        //      ^   : pos 6; 5 -> 6 = **11 ttl moves**

        // distance shouldn't be negative, so add 6;
        // result of 0 = wrap to same position = +6
        const moves_addition = if (((6 + pos - last_pos) % 6) == 0) 6 else ((6 + pos - last_pos) % 6);
        total_moves += moves_addition;
        last_pos = pos;
    }

    std.debug.print("Total moves: {d}", .{total_moves});
}
