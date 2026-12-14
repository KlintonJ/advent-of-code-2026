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
    // p1 worked on local constraints between neighboring cells, but
    // p2 added the constraint that ever trace on the board needs to
    // belong to a single, connected, closed circuit;
    //
    // so now we model in terms of constraint satisfaction / graph search;
    //
    // the same basic representation logic from p1 is kept, the new graph-based
    // terms are:
    // - each non-obstruction cell is a vertex
    // - each connection between adjacent cells is an edge
    // - every vertex must have exactly two selected edges
    // - all vertices must belong to one connected component
    //
    // we keep most of the local constraint propagation from the old deduce() fn
    // and combine it w/ global connectivity checks and the ability to backtrack;
    //
    // algo:
    // 1. do local constraint propagation from p1 to eliminate shapes that cannot
    // agree w/ their neighboring cells; repeat until no more candidates can be
    // eliminated;
    //
    // 2. construct an implicit graph using the remaining candidates; and edge
    // between 2 neighboring cells is possible if both cells have at least one
    // candidate that supports the connection; use BFS to check whether all
    // non-obstruction cells are reachable; if the graph is disconnected, the
    // current candidate config cannot produce one connected circuit, so the
    // branch is invalid; this condition is necessary;
    //
    // 3. if local propagation reaches a stable state and the possible connectivity
    // graph is still connected, but some cells have multiple remaining candidates,
    // we make a tmp choice by choosing an unresolved cell (one w/ minimum remaining
    // values); try each remaining candidate, temporarily restrict the cell to that
    // candidate, run local propagation again, check possible connectivity again,
    // and recursively continue if the branch remains valid ; if a branch produces a
    // contradiction or disconnected graph, undo its changes and try another candidate;
    //
    // 4. maintain a trail of candidate changes; each entry records which cell changed,
    // and its prev candidate mask; record the trail len before entering a branch; if
    // the branch fails, roll back all changes made since that point;
    //
    // 5. if every non-obstruction cell has exactly one remaining candidate, every trace
    // shape is determined;
    //
    // 6. calculate the total printing time w/ p1 logic
    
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

    const seen = try arena.alloc(bool, board.cells.len);
    const queue = try arena.alloc(usize, board.cells.len);

    var solver = Solver{
        .board = &board,
        .allocator = arena,
        .seen = seen,
        .queue = queue,
    };

    if (!try solver.solve()) return error.NoValidCircuit;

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

    

    fn totalPrintTime(self: *const Board) u128 {
        var total: u128 = 0;

        for (self.cells, 0..) |cell, idx| {
            if (cell.is_obstruction) continue;

            const shape = onlyShape(cell.candidates) orelse continue;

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

    fn canConnect(self: *const Board, idx: usize, direction: Direction) bool {
        const cell = self.cells[idx];

        if (cell.is_obstruction) return false;

        for (shapes) |shape| {
            const shape_bit = shape.shapeBit();

            if ((cell.candidates & shape_bit) != 0 and shape.hasConnection(direction)) {
                return true;
            }
        }

        return false;
    }

    fn edgePossible(self: *const Board, idx: usize, direction: Direction) bool {
        const neighbor_idx = self.neighborIndex(self._x(idx), self._y(idx), direction) orelse return false;

        return self.canConnect(idx, direction) and self.canConnect(neighbor_idx, direction.opposite());
    }

    fn possibleGraphConnected(self: *const Board, seen: []bool, queue: []usize) bool {
        @memset(seen, false);

        var trace_count: usize = 0;
        var start: ?usize = null;

        for (self.cells, 0..) |cell, idx| {
            if (cell.is_obstruction) continue;

            trace_count += 1;
            if (start == null) start = idx;
        }

        // no trace cells means there is no circuit
        const start_idx = start orelse return false;

        var head: usize = 0;
        var tail: usize = 0;
        var reached: usize = 0;

        queue[tail] = start_idx;
        tail += 1;
        seen[start_idx] = true;
        reached += 1;

        while (head < tail) {
            const idx = queue[head];
            head += 1;

            for (directions) |direction| {
                const next_idx = self.neighborIndex(self._x(idx), self._y(idx), direction) orelse continue;

                if (seen[next_idx]) continue;
                if (!self.edgePossible(idx, direction)) continue;

                seen[next_idx] = true;
                queue[tail] = next_idx;
                tail += 1;
                reached += 1;
            }
        }
        return reached == trace_count;
    }

    fn chooseBranchCell(self: *const Board) ?usize {
        var best_idx: ?usize = null;
        var best_count: u8 = 7;

        for (self.cells, 0..) |cell, idx| {
            if (cell.is_obstruction) continue;

            const count = @popCount(cell.candidates);

            if (count > 1 and count < best_count) {
                best_idx = idx;
                best_count = count;
            }
        }

        return best_idx;
    }
};

const TrailEntry = struct {
    idx: usize,
    prev_candidates: u8,
};

const Solver = struct {
    allocator: Allocator,
    board: *Board,

    seen: []bool,
    queue: []usize,

    trail: std.ArrayList(TrailEntry) = .empty,

    fn setCandidates(self: *Solver, idx: usize, new_candidates: u8) !void {
        const old_candidates = self.board.cells[idx].candidates;

        if (old_candidates == new_candidates) return;

        try self.trail.append(
            self.allocator,
            .{
                .idx = idx,
                .prev_candidates = old_candidates,
            },
        );

        self.board.cells[idx].candidates = new_candidates;
    }

    fn rollback(self: *Solver, mark: usize) void {
        std.debug.assert(mark <= self.trail.items.len);
        
        while (self.trail.items.len > mark) {
            const entry = self.trail.pop().?;

            self.board.cells[entry.idx].candidates = entry.prev_candidates;
        }
    }

    fn propagate(self: *Solver) !bool {
        while (true) {
            var changed = false;

            for (self.board.cells, 0..) |*cell, idx| {
                if (cell.is_obstruction) continue;

                if (cell.candidates == 0) return false;

                const x = self.board._x(idx);
                const y = self.board._y(idx);

                var new_candidates: u8 = 0;

                for (shapes) |shape| {
                    const shape_bit = shape.shapeBit();

                    // ignore shapes that were already eliminated
                    if ((cell.candidates & shape_bit) == 0) continue;

                    var candidate_valid: bool = true;

                    for (directions) |direction| {
                        const connection = shape.hasConnection(direction);

                        const neighbor_idx = self.board.neighborIndex(x, y, direction);

                        if (neighbor_idx) |neighbor_idx_val| {
                            const neighbor = self.board.cells[neighbor_idx_val];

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

                if (new_candidates == 0) return false;

                if (new_candidates != cell.candidates) {
                    try self.setCandidates(idx, new_candidates);
                    changed = true;
                }
            }

            // no more candidates were eliminated
            if (!changed) return true;
        }
    }

    fn solve(self: *Solver) !bool {
        const entry_mark = self.trail.items.len;

        // try local deduction first
        if (!try self.propagate()) {
            self.rollback(entry_mark);
            return false;
        }

        // reject impossible global connectivity
        if (!self.board.possibleGraphConnected(self.seen, self.queue)) {
            self.rollback(entry_mark);
            return false;
        }

        // find an unresolved cell
        const idx = self.board.chooseBranchCell() orelse {
            // means all cells are determined and thus we
            // have a complete circuit
            return true;
        };

        const candidates = self.board.cells[idx].candidates;

        // try each remaining candidates
        for (shapes) |shape| {
            const shape_bit = shape.shapeBit();

            if ((candidates & shape_bit) == 0) continue;

            const branch_mark = self.trail.items.len;

            // make a tmp assignment
            try self.setCandidates(idx, shape_bit);

            // propagate and search recursively
            if (try self.solve()) {
                return true;
            }

            // failed branch, so restore its changes
            self.rollback(branch_mark);
        }

        // all candidates failed; restore all changes
        self.rollback(entry_mark);

        return false;
    }
};
