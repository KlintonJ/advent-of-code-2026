const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    // const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day3_inputs.txt",
        .{ .mode = .read_only },
    );
    // 141 lines; 141 expected line len
    // 141 bytes for chars, 1 byte for line ending
    var chars_data: [20_022]u8 = undefined;
    const bytes_read = try file.readPositionalAll(
        io,
        &chars_data,
        0,
    );

    if (bytes_read > chars_data.len) {
        std.log.err("Expected less than: {d}, Actual size: {d}\n", .{chars_data.len, bytes_read});
        return error.LargerThanExpected;
    }

    // thought process:
    // scan as @Vector(141, bool) so we scan entire rows at a time.
    // save previous results in a []@Vector() and progressively
    // check against it for new squares;
    //
    // if a pair of '#' in a row have the same horizontal dist btwn
    // them as vertical dist btwn them and a twin pair in another row,
    // then a square is present

    var lines: [141][141]u8 = undefined;
    var token_iter = std.mem.tokenizeScalar(u8, chars_data[0..], '\n');
    var i: usize = 0;
    while (token_iter.next()) |token| {
        std.debug.assert(i < lines.len);
        for (token, 0..) |c, j| {
            lines[i][j] = c;
        }
        i += 1;
    }
    
    const Row141 = @Vector(141, bool);
    const false_vec141: Row141 = @splat(false);

    var num_squares: usize = 0;

    var cur_row: Row141 = @splat(false);
    var prev_rows: [lines.len]Row141 = undefined;

    for (lines, 0..) |row, row_idx| {
        inline for (row, 0..) |c, col| {
            cur_row[col] = c == '#';
        }

        prev_rows[row_idx] = cur_row;

        if (row_idx > 0) {
            for (prev_rows[0..row_idx], 0..) |prev_row, prev_idx| {
                const vert_dist = row_idx - prev_idx;

                // effectively logical AND
                const shared: Row141 = @select(bool, cur_row, prev_row, false_vec141);
                const shared_arr: [141]bool = shared;

                if (vert_dist >= row.len) continue;

                for (0..row.len - vert_dist) |col| {
                    if (shared_arr[col] and shared_arr[col + vert_dist]) {
                        num_squares += 1;
                    }
                }
            }
        }
    }

    std.debug.print("Num squares: {d}\n", .{num_squares});
}
