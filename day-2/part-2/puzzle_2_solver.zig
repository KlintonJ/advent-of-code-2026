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

    const instructions = program_data[0 .. bytes_read - 1];
    
    const base_order = "roygbv";

    // "re-sort" the data

    var remaining = instructions;
    var remaining_len = remaining.len;
    var reordered: [1024]u8 = undefined;
    var cur_pos: usize = 1;

    while (remaining_len > 0) {
        var best_idx: usize = 0;
        var best_pos: usize = 0;
        var best_dist: usize = 0;

        for (remaining[0..remaining_len], 0..) |instr, i| {
            const pos = positionOf(base_order, instr) orelse {
                std.log.err("Invalid instruction: {c}", .{instr});
                return error.InvalidInstruction;
            };

            const dist = calcDist(cur_pos, pos, base_order.len);

            if (i == 0 or dist > best_dist) {
                best_idx = i;
                best_pos = pos;
                best_dist = dist;
            }
        }

        const output_i = instructions.len - remaining_len;
        reordered[output_i] = remaining[best_idx];

        cur_pos = best_pos;

        remaining[best_idx] = remaining[remaining_len - 1];
        remaining_len -= 1;
    }

    // calc new dist traveled
    var total_moves: usize = 0;
    var last_pos: usize = 1;

    for (reordered[0..instructions.len]) |instr| {
        const pos = positionOf(base_order, instr) orelse {
            std.log.err("Invalid instruction: {c}", .{instr});
            return error.InvalidInstruction;
        };

        total_moves += calcDist(last_pos, pos, base_order.len);
        last_pos = pos;
    }

    std.debug.print("Total moves: {d}", .{total_moves});
}

fn calcDist(cur: usize, next: usize, ring_size: usize) usize {
    const dist = (next + ring_size - cur) % ring_size;

    return if (dist == 0) ring_size else dist;
}

fn positionOf(base_order: []const u8, instruction: u8) ?usize {
    for (base_order, 0..) |candidate, i| {
        if (candidate == instruction) {
            return i + 1;
        }
    }

    return null;
}
