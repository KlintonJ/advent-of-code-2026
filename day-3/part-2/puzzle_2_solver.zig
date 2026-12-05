const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

// 141 lines; 141 expected line len
const src_rows: usize = 141;
const src_cols: usize = 141;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day3_inputs.txt",
        .{ .mode = .read_only },
    );
    
    // 141*141 bytes for chars, 1*141 bytes for line endings
    const num_elem = src_rows * (src_cols + 1);
    var chars_data: [num_elem]u8 = undefined;
    const bytes_read = try file.readPositionalAll(
        io,
        &chars_data,
        0,
    );

    if (bytes_read != chars_data.len) {
        std.log.err("Expected less than: {d}, Actual size: {d}\n", .{chars_data.len, bytes_read});
        return error.LargerThanExpected;
    }

    var trees: std.ArrayList(Point) = .empty;
    defer trees.deinit(arena);

    var lines: [src_rows][src_cols]u8 = undefined;
    var token_iter = std.mem.tokenizeScalar(u8, chars_data[0..bytes_read], '\n');
    var i: usize = 0;
    while (token_iter.next()) |token| {
        std.debug.assert(i < lines.len);
        for (token, 0..) |c, j| {
            lines[i][j] = c;

            // candidate coord if it contains '#'
            if (c == '#') {
                try trees.append(arena, .{
                    .row = @intCast(i),
                    .col = @intCast(j),
                });
            }
        }
        i += 1;
    }
    
    // thought process:
    // since p2 seems to be more focused on point-to-point relationships,
    // i set this up in terms of "trees"/coords; no attempts to optimize
    // for now
    //
    // - a, b are trees (the top left and bottom right corners, respectively);
    // - the delta in their rows & cols is the difference between two
    //   potential diagonal endpoints;
    // - a 90 degree rotation would turn (row_delta, col_delta) into
    //   (-col_delta, row_delta)
    // - if we take half the rotated vector, we can get the remaining
    //   corners: other1, other2
    // - if other1 and other2 are inside the grid and both contain '#', then
    //   we have a square

    var num_squares: usize = 0;
    for (trees.items, 0..) |a, tree_idx| {
        for (trees.items[tree_idx + 1 ..]) |b| {
            const row_delta = b.row - a.row;
            const col_delta = b.col - a.col;

            const row_num = a.row + b.row - col_delta;
            const col_num = a.col + b.col + row_delta;

            if (@mod(row_num, 2) != 0 or @mod(col_num, 2) != 0) continue;

            const other1 = Point{
                .row = @divExact(row_num, 2),
                .col = @divExact(col_num, 2),
            };
            const other2 = Point{
                .row = a.row + b.row - other1.row,
                .col = a.col + b.col - other1.col,
            };

            if (contains('#', &lines, other1) and contains('#', &lines, other2)) {
                num_squares += 1;
            }
        }

    }

    // since every square has 2 diagonals, when we enumerate all pairs of trees
    // we encounter both of them; both pairs make the same vertices, so we
    // div by 2 to get the actual square count
    std.debug.assert(num_squares % 2 == 0);
    std.debug.print("Num squares: {d}\n", .{num_squares / 2});
}

const Point = struct {
        row: isize,
        col: isize,
    };

fn contains(
    char: u8,
    grid: *const [src_rows][src_cols]u8,
    point: Point,
) bool {
    if (point.row < 0 or point.row >= src_rows or
        point.col < 0 or point.col >= src_cols)
    {
        return false;
    }

    return grid[@intCast(point.row)][@intCast(point.col)] == char;
}
