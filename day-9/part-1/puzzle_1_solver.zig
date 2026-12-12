const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day9_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    // thought process:
    // represent the board as a 2x2 grid w/ each cell as either:
    // - an obstruction ('#')
    // - a known trace (Shape)
    // - a damaged trace (unknown, '.')
    //
    // bc each trace connects in exactly 2 directions there are
    // only 6 possible trace shapes:
    // - vertical (NS)
    // - horizontal (EW)
    // - southeast
    // - southwest
    // - northeast
    // - northwest
    //
    // we can model each damaged cell as a set of possible shapes
    // (a candidate domain);
    //
    // if:
    // - known trace: the domain contains only their known shape
    // - damaged trace: initially contains all shapes
    // - obstructions: there are no possible shapes
    //
    // candidate domains can be represented w/ bitmasks;
    //
    // adjacent cells must agree on whether they connect to
    // one another:
    // - if A connects east, B must connect west
    // - if A does NOT connect east, B must NOT connect west
    // - this applies to all four directions
    //
    // also traces cannot connect into obstructions, and traces
    // cannot connect outside the board's boundaries;
    //
    // we can use those constraints to eliminate impossible candidates
    // from each cell's domain;
    //
    // deduction algo:
    // 1. iterate over every non-obstruction cell
    // 2. for each candidate shape:
    //      - check the connection state for all 4 directions
    //      - verify that each neighboring cell has at least one
    //        candidate that supports the same connection state
    //      - eliminate the candidate if any neighboring constraint
    //        cannot be satisfied
    // 3. repeat while any candidates are eliminated
    //
    // candidates are only ever removed, so eventually it reaches a
    // stable state;
    //
    // once the board is stable, cells w/ exactly one remaining candidate have a
    // determinable shape, and cells w/ multiple remain unresolved;
    //
    // then we can calc the printing time of the known/deduced traces;
    //
    // base print time depends on the trace shape; the position factor is based on
    // the cell's coords:
    // F(x, y) = 1 + y + (1000 * x)
    //
    // x is the col (zero-based), and y is the row (zero-based);
    //
    // total print time is the sum of (base print time * factor);

    var is_first: bool = true;
    var width: usize = 0;
    var height: usize = 0;

    var line_iter = std.mem.tokenizeAny(u8, input[0..], "\n");
    while (line_iter.next()) |raw_line| {
        if (is_first) {
            for (raw_line) |_| {
                width += 1;
            }
            is_first = false;
        }
        height += 1;
    }
    line_iter.reset();

    var board: Board = try .init(arena, width, height);
    var y: usize = 0;

    while(line_iter.next()) |raw_line| {
        for (raw_line, 0..) |c, x| {
            board.cells[board.index(x, y)] = try .fromChar(c);
        }
        y += 1;
    }

    try board.deduce();

    const ttl_time = board.totalPrintTime();

    std.debug.print("Print Time: {d}", .{ttl_time});
}

const Shape = enum(u3) {
    vertical,   // |
    horizontal, // -
    southeast,  // F
    southwest,  // 7
    northeast,  // L
    northwest,  // J

    fn hasConnection(self: Shape, direction: Direction) bool {
        return switch (self) {
            .vertical => direction == .north or direction == .south,
            .horizontal => direction == .east or direction == .west,
            .southeast => direction == .south or direction == .east,
            .southwest => direction == .south or direction == .west,
            .northeast => direction == .north or direction == .east,
            .northwest => direction == .north or direction == .west,
        };
    }

    fn shapeBit(self: Shape) u8 {
        return @as(u8, 1) << @intFromEnum(self);
    }

    fn basePrintTime(self: Shape) u64 {
        return switch (self) {
            .vertical => 2,
            .horizontal => 3,
            .southeast => 5,
            .southwest => 7,
            .northeast => 11,
            .northwest => 13,
        };
    }

    fn fromChar(char: u8) !Shape {
        return switch (char) {
            '|' => .vertical,
            '-' => .horizontal,
            'F' => .southeast,
            '7' => .southwest,
            'L' => .northeast,
            'J' => .northwest,
            else => return error.InvalidTile,
        };
    }
};

const all_shapes: u8 = 0b0011_1111;

const shapes = [_]Shape{
    .vertical,
    .horizontal,
    .southeast,
    .southwest,
    .northeast,
    .northwest,
};

const Direction = enum {
    north,
    east,
    south,
    west,

    fn opposite(self: Direction) Direction {
        return switch (self) {
            .north => .south,
            .east => .west,
            .south => .north,
            .west => .east,
        };
    }
};

const directions = [_]Direction{
    .north,
    .east,
    .south,
    .west,
};

const Cell = struct {
    is_obstruction: bool = false,
    candidates: u8 = all_shapes,

    fn fromChar(char: u8) !Cell {
        if (char == '#') {
            return .{
                .is_obstruction = true,
                .candidates = 0,
            };
        }

        if (char == '.') {
            return .{};
        }

        const shape: Shape = try .fromChar(char);

        return .{
            .candidates = shape.shapeBit(),
        };
    }
};

fn neighborSupports(neighbor: Cell, direction: Direction, must_connect: bool) bool {
    if (neighbor.is_obstruction) {
        return !must_connect;
    }

    for (0..@popCount(all_shapes)) |i| {
        const tag: u3 = @intCast(i);
        const shape: Shape = @enumFromInt(tag);
        const shape_bit: u8 = shape.shapeBit();

        if ((neighbor.candidates & shape_bit) == 0) continue;

        if (shape.hasConnection(direction) == must_connect) return true;
    }
    return false;
}

const Board = struct {
    width: usize,
    height: usize,
    cells: []Cell,

    fn init(allocator: Allocator, width: usize, height: usize) !Board {
        std.debug.assert(width > 0);
        std.debug.assert(height > 0);

        const ttl = width * height;
        const cells = try allocator.alloc(Cell, ttl);
        @memset(cells, .{});

        return .{
            .width = width,
            .height = height,
            .cells = cells,
        };
    }

    fn deinit(self: *Board, allocator: Allocator) void {
        allocator.free(self.cells);
        self.* = undefined;
    }

    fn index(self: *const Board, x: usize, y: usize) usize {
        return y * self.width + x;
    }

    fn cell(self: *const Board, x: usize, y: usize) Cell {
        return self.cells[self.index(x, y)];
    }

    fn _x(self: *const Board, idx: usize) usize {
        return idx % self.width;
    }

    fn _y(self: *const Board, idx: usize) usize {
        std.debug.assert(self.width > 0);
        return idx / self.width;
    }

    fn neighborIndex(
        self: *const Board,
        x: usize,
        y: usize,
        direction: Direction,
    ) ?usize {
        return switch (direction) {
            .north => if (y > 0) self.index(x, y - 1) else null,
            .east => if (x + 1 < self.width) self.index(x + 1, y) else null,
            .south => if (y + 1 < self.height) self.index(x, y + 1) else null,
            .west => if (x > 0) self.index(x - 1, y) else null,
        };
    }

    fn deduce(self: *Board) !void {
        while (true) {
            var changed = false;

            for (self.cells, 0..) |*_cell, idx| {
                if (_cell.is_obstruction) continue;

                if (_cell.candidates == 0) return error.Contradiction;

                const x = self._x(idx);
                const y = self._y(idx);

                var new_candidates: u8 = 0;

                for (shapes) |shape| {
                    const shape_bit = shape.shapeBit();

                    // ignore shapes that were already eliminated
                    if ((_cell.candidates & shape_bit) == 0) continue;

                    var candidate_valid: bool = true;

                    for (directions) |direction| {
                        const connection = shape.hasConnection(direction);

                        const neighbor_idx = self.neighborIndex(x, y, direction);

                        if (neighbor_idx) |neighbor_idx_val| {
                            const neighbor = self.cells[neighbor_idx_val];

                            if (!neighborSupports(neighbor, direction.opposite(), connection)) {
                                candidate_valid = false;
                                break;
                            }
                        }
                        else {
                            // no neighbor means it is a board boundary
                            if (connection) {
                                candidate_valid = false;
                                break;
                            }
                        }
                    }

                    if (candidate_valid) {
                        new_candidates |= shape_bit;
                    }
                }

                if (new_candidates == 0) return error.Contradiction;

                if (new_candidates != _cell.candidates) {
                    _cell.candidates = new_candidates;
                    changed = true;
                }
            }

            // no more candidates were eliminated
            if (!changed) return;
        }
    }

    fn totalPrintTime(self: *const Board) u128 {
        var total: u128 = 0;

        for (self.cells, 0..) |_cell, idx| {
            if (_cell.is_obstruction) continue;

            const shape = onlyShape(_cell.candidates) orelse continue;

            const x = self._x(idx);
            const y = self._y(idx);

            const factor: u128 = 1 + @as(u128, @intCast(y)) + 1000 * @as(u128, @intCast(x));
            total += @as(u128, shape.basePrintTime()) * factor;
        }

        return total;
    }

    fn onlyShape(candidates: u8) ?Shape {
        if (@popCount(candidates) != 1) return null;

        const tag: u3 = @intCast(@ctz(candidates));
        return @enumFromInt(tag);
    }
};
