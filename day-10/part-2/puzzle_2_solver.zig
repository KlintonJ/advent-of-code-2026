const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day10_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    // thought process:
    // p2's broadcast mode makes it such that every instruction applies
    // the same direction to every robot in the group, and thus every
    // robot moves if able (doing nothing otherwise);
    //
    // i kept the general state representation from p1, but the
    // transition fn becomes:
    // 1. determine which robots have traversable destinations;
    // 2. determine which robots are blocked by other robots
    //    that cannot move;
    // 3. propagate those blocking constraints until no more
    //    robots are prevented from moving;
    // 4. apply all remaining movements simultaneously;
    // 5. sort the resulting positions;
    //
    // we still need to find the minimum number of instructions,
    // so i kept the A* search, but changed the heuristic fn bc
    // its minimum sum assignment no longer works when one
    // broadcast instruction can move multiple robots at once;
    //
    // instead we use a minimum-maximum assignment:
    // - each robot must eventually occupy a distinct shelter;
    // - the cost of assigning a robot to a shelter is its
    //   shortest path distance to that shelter;
    // - for a given assignment, take the max individual
    //   distance rather than the sum;
    // - choose the assignment that minimizes this maximum;

    var region_rows = std.ArrayList([]const u8).empty;

    var product: u128 = 1;

    var line_iter = std.mem.splitScalar(u8, input[0..], '\n');
    
    while (true) {
        const raw_line = line_iter.next();
        const line =
            if (raw_line) |raw|
                std.mem.trim(u8, raw, " \t")
            else
                "";

        // regions are separated by blank lines
        if (line.len == 0) {
            // end of region
            if (region_rows.items.len > 0) {
                var region_arena = std.heap.ArenaAllocator.init(arena);
                defer region_arena.deinit();
                const region_allocator = region_arena.allocator();

                const height = region_rows.items.len;
                const width = region_rows.items[0].len;

                var num_robots: usize = 0;
                var num_shelters: usize = 0;

                for (region_rows.items) |row| {
                    if (row.len != width) return error.InvalidRowWidth;

                    for (row) |c| {
                        if (c == '@') num_robots += 1;
                        if (c == 'S') num_shelters += 1;
                    }
                }

                if (num_robots == 0) return error.NoRobots;

                const tiles = try region_allocator.alloc(Region.Tile, width * height);
                const robot_positions = try region_allocator.alloc(usize, num_robots);
                const shelter_positions = try region_allocator.alloc(usize, num_shelters);

                var region: Region = .{
                    .tiles = tiles,
                    .robot_start_positions = robot_positions,
                    .shelter_positions = shelter_positions,
                    .height = height,
                    .width = width,
                };

                var robot_idx: usize = 0;
                var shelter_idx: usize = 0;

                for (region_rows.items, 0..) |row, y| {
                    for (row, 0..) |c, x| {
                        const idx = region.index(x, y);

                        region.tiles[idx] = Region.Tile.fromChar(c) orelse return error.InvalidTile;

                        if (c == '@') {
                            region.robot_start_positions[robot_idx] = idx;
                            robot_idx += 1;
                        }
                        else if (c == 'S') {
                            region.shelter_positions[shelter_idx] = idx;
                            shelter_idx += 1;
                        }
                    }
                }

                var solver: Solver = .{
                    .region = &region,
                    .allocator = region_allocator,
                    .best_g = std.StringHashMap(usize).init(region_allocator),
                };

                const dist = try solver.aStar();

                product *= @as(u128, @intCast(dist));

                region_rows.clearRetainingCapacity();
            }

            if (raw_line == null) break;
            continue;
        }

        try region_rows.append(arena, line);
    }

    std.debug.print("Ttl: {d}", .{product});
}

const Solver = struct {
    region: *Region,
    allocator: Allocator,

    best_g: std.StringHashMap(usize),
    open: OpenSet = .empty,

    shelter_distances: []usize = &.{},
    assignment_dp: []usize = &.{},

    move_flags: []bool = &.{},

    fn aStar(self: *Solver) !usize {
        try self.prepareShelterDistances();
        try self.prepareAssignmentDp();

        const desc = std.sort.desc(usize);

        const initial = try self.allocator.dupe(usize, self.region.robot_start_positions);

        std.sort.heap(usize, initial, {}, desc);

        const initial_h = (try self.heuristic(initial)) orelse return error.NoSolution;

        try self.best_g.put(std.mem.sliceAsBytes(initial), 0);

        try self.open.push(
            self.allocator,
            .{
                .positions = initial,
                .g = 0,
                .h = initial_h,
            },
        );

        const scratch = try self.allocator.alloc(usize, initial.len);
        self.move_flags = try self.allocator.alloc(bool, initial.len);

        while (self.open.pop()) |current| {
            const current_key = std.mem.sliceAsBytes(current.positions);

            // ignore outdated queue entries
            const best = self.best_g.get(current_key) orelse continue;

            if (best != current.g) continue;

            var goal_met = true;

            for (current.positions) |pos| {
                if (self.region.tiles[pos] != .shelter) {
                    goal_met = false;
                    break;
                }
            }

            if (goal_met) return current.g;

            for (directions) |direction| {
                // generate the next complete config
                if (!self.broadcastMove(current.positions, direction, scratch)) continue;

                const next_g = current.g + 1;
                const scratch_key = std.mem.sliceAsBytes(scratch);

                // a config already reached more cheaply doesn't need
                // to be queued again
                if (self.best_g.get(scratch_key)) |old_g| {
                    if (old_g <= next_g) continue;
                }

                // calc new lower bound est
                const next_h = (try self.heuristic(scratch)) orelse continue;

                // only persist new or improved configs
                const next = try self.allocator.dupe(usize, scratch);
                const next_key = std.mem.sliceAsBytes(next);

                try self.best_g.put(next_key, next_g);

                try self.open.push(
                    self.allocator,
                    .{
                        .positions = next,
                        .g = next_g,
                        .h = next_h,
                    },
                );
            }
        }

        return error.NoSolution;
    }

    fn broadcastMove(
        self: *Solver,
        positions: []const usize,
        direction: Direction,
        output: []usize,
    ) bool {
        std.debug.assert(positions.len == output.len);
        std.debug.assert(positions.len == self.move_flags.len);

        @memset(self.move_flags, false);

        for (positions, 0..) |pos, i| {
            const dest = self.region.neighborIndex(pos, direction) orelse continue;

            if (self.region.tiles[dest] == .crystal) continue;

            self.move_flags[i] = true;
        }

        while (true) {
            var changed = false;

            for (positions, 0..) |pos, i| {
                if (!self.move_flags[i]) continue;

                const dest = self.region.neighborIndex(pos, direction).?;

                if (robotAt(positions, dest)) |occupant_idx| {
                    if (!self.move_flags[occupant_idx]) {
                        self.move_flags[i] = false;
                        changed = true;
                    }
                }
            }

            if (!changed) break;
        }

        // apply all movements to the output config
        @memcpy(output, positions);

        for (positions, 0..) |pos, i| {
            if (!self.move_flags[i]) continue;

            output[i] = self.region.neighborIndex(pos, direction).?;
        }

        std.sort.heap(usize, output, {}, std.sort.desc(usize));

        // whether anything actually moved
        return !std.mem.eql(usize, positions, output);
    }

    fn robotAt(positions: []const usize, position: usize) ?usize {
        for (positions, 0..) |pos, i| {
            if (pos == position) return i;
        }
        return null;
    }
    
    fn prepareAssignmentDp(self: *Solver) !void {
        const shelter_count = self.region.shelter_positions.len;

        if (shelter_count >= @bitSizeOf(usize)) {
            return error.TooManySheltersForBitmask;
        }

        // HACK: compiler specifically demands u6
        const shift: u6 = @intCast(shelter_count);
        const state_count = @as(usize, 1) << shift;

        self.assignment_dp = try self.allocator.alloc(usize, state_count);
    }

    fn prepareShelterDistances(self: *Solver) !void {
        const tile_count = self.region.tiles.len;
        const shelter_count = self.region.shelter_positions.len;
        const infinity = std.math.maxInt(usize);

        self.shelter_distances = try self.allocator.alloc(usize, shelter_count * tile_count);

        const queue = try self.allocator.alloc(usize, tile_count);

        for (self.region.shelter_positions, 0..) |source, shelter_idx| {
            const offset = shelter_idx * tile_count;
            const distances = self.shelter_distances[offset .. offset + tile_count];

            @memset(distances, infinity);

            var head: usize = 0;
            var tail: usize = 0;

            distances[source] = 0;
            queue[tail] = source;
            tail += 1;

            while (head < tail) {
                const current = queue[head];
                head += 1;

                for (directions) |direction| {
                    const next = self.region.neighborIndex(current, direction) orelse continue;

                    if (self.region.tiles[next] == .crystal) continue;
                    if (distances[next] != infinity) continue;

                    distances[next] = distances[current] + 1;

                    queue[tail] = next;
                    tail += 1;
                }
            }
        }
    }

    fn heuristic(self: *Solver, positions: []const usize) !?usize {
        const shelter_count = self.region.shelter_positions.len;
        const robot_count = positions.len;
        const tile_count = self.region.tiles.len;

        const infinity = std.math.maxInt(usize);

        if (shelter_count < robot_count) return null;

        const state_count = self.assignment_dp.len;
        @memset(self.assignment_dp, infinity);

        self.assignment_dp[0] = 0;

        for (0..state_count) |mask| {
            const assigned = @popCount(mask);

            if (assigned >= robot_count) continue;

            const current_cost = self.assignment_dp[mask];
            if (current_cost == infinity) continue;

            const robot_pos = positions[assigned];

            for (0..shelter_count) |s| {
                const bit: usize = @as(usize, 1) << @intCast(s);

                // shelter already assigned
                if ((mask & bit) != 0) continue;

                const distance = self.shelter_distances[s * tile_count + robot_pos];

                // this robot cannot reach the shelter
                if (distance == infinity) continue;

                const next_mask = mask | bit;
                const next_cost = @max(current_cost, distance);

                if (next_cost < self.assignment_dp[next_mask]) {
                    self.assignment_dp[next_mask] = next_cost;
                }
            }
        }

        // we may have more shelters than
        var best: usize = infinity;

        for (0..state_count) |mask| {
            if (@popCount(mask) != robot_count) continue;

            best = @min(best, self.assignment_dp[mask]);
        }

        if (best == infinity) return null;

        return best;
    }
};

const OpenSet = std.PriorityQueue(SearchNode, void, SearchNode.lessThan);

const SearchNode = struct {
    positions: []usize,
    g: usize,
    h: usize,

    fn f(self: SearchNode) usize {
        return self.g + self.h;
    }

    fn lessThan(_: void, a: SearchNode, b: SearchNode) std.math.Order {
        const f_order = std.math.order(a.f(), b.f());

        if (f_order != .eq) return f_order;

        // prefer greater g when f is equal
        return std.math.order(b.g, a.g);
    }
};

const Region = struct {
    tiles: []Tile,
    robot_start_positions: []usize,
    shelter_positions: []usize,
    
    height: usize,
    width: usize,

    const Tile = enum {
        path,
        crystal,
        shelter,

        fn fromChar(char: u8) ?Tile {
            if (char == '#') {
                return .crystal;
            }
            else if (char == '.') {
                return .path;
            }
            else if (char == 'S') {
                return .shelter;
            }
            // robots always start on a path;
            // robot positions are kept in the
            // BFS state
            else if (char == '@') {
                return .path;
            }
            
            return null;
        }
    };

    fn index(self: *const Region, x: usize, y: usize) usize {
        return y * self.width + x;
    }

    fn _x(self: *const Region, idx: usize) usize {
        return idx % self.width;
    }

    fn _y(self: *const Region, idx: usize) usize {
        return idx / self.width;
    }

    fn neighborIndex(self: *const Region, idx: usize, direction: Direction) ?usize {
        const x = self._x(idx);
        const y = self._y(idx);

        return switch (direction) {
            .left => if (x > 0) self.index(x - 1, y) else null,
            .right => if (x + 1 < self.width) self.index(x + 1, y) else null,
            .up => if (y > 0) self.index(x, y - 1) else null,
            .down => if (y + 1 < self.height) self.index(x, y + 1) else null,
        };
    }
};

const Direction = enum {
    left,
    right,
    down,
    up,
};

const directions = [_]Direction{
    .left,
    .right,
    .down,
    .up,
};
