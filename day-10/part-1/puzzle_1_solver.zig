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
    // we can model this as shortest path problem where:
    // - each state represents the positions of all robots
    // - each transition represents moving exactly one robot
    // - the goal is a state where every robot occupies a shelter
    // - every transition has a cost of 1
    //
    // i originally tried BFS, but found that it quickly led to OOM with
    // my implementation at the time;
    //
    // since the region inputs are static, I went with A* instead;
    //
    // robots are interchangable, so their identities don't matter, thus
    // we can canonicalize each state by sorting the robot positions (this
    // ensures each permutation of the state is treated as the same state);
    //
    // for A*:
    // - G := actual cost accumulated so far
    // - H := estimated minimum remaining cost
    // - F := G + H
    // 
    // to construct H, we calculate the shortest path distance from every
    // traversable position to every shelter;
    //
    // these distances are independent of robot positions, so we precompute
    // them once per region using BFS from each shelter (other robots are
    // ignored during this);
    //
    // we then formulate the heuristic as a minimum cost assignment problem:
    // - every robot must be assigned to a distict shelter
    // - the cost of assigning a robot to a shelter is its precomputed
    //   shortest path distance to that shelter
    // - choose the assignment with the smallest total distance
    //
    // this gives us a lower bound on the remaining instructions because it
    // ignores interference between robots;
    //
    // the heuristic is admissible bc it never overestimates the actual
    // remaining cost;
    //
    // we solve the assignment problem using bitmask dynamic programming over
    // subsets of shelters;
    //
    // each bit represents whether a shelter has already been assigned and DP
    // stores the minimum assignment cost for each subset;
    //
    // the A* solver maintains:
    // - a priority queue of configs, ordered by F
    // - a map of configs to their best known G cost
    //
    // when expanding a config we:
    // 1. try moving each robot in each of the four directions;
    // 2. reject moves outside the board, into crystals, or into
    //    positions occupied by another robot;
    // 3. create the resulting configuration and sort its positions;
    // 4. calculate its new G cost and compare it against the best
    //    previously known cost for that config;
    // 5. if this is a new or cheaper route, calculate H and add the
    //    config to the priority queue;
    //
    // bc the priority queue doesn't support decrease key, improved
    // configs are inserted as new entries, and outdated entries are
    // ignored when popped if their G cost no longer matches the best
    // known cost;
    //
    // when 2 configs have the same F cost, we prefer the one with the
    // larget G const;
    //
    // the first non-outdated goal config removed from the priority
    // queue gives the minimum instruction count;
    //
    // we solve each region independently and multiply their minimum
    // instruction counts together;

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

            for (current.positions, 0..) |robot, robot_idx| {
                for (directions) |direction| {
                    const new_idx = self.region.neighborIndex(robot, direction) orelse continue;

                    if (self.region.tiles[new_idx] == .crystal) continue;

                    if (isOccupied(current.positions, robot_idx, new_idx)) continue;

                    @memcpy(scratch, current.positions);
                    scratch[robot_idx] = new_idx;

                    std.sort.heap(usize, scratch, {}, desc);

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
        }

        return error.NoSolution;
    }
    
    fn isOccupied(positions: []const usize, moving_idx: usize, dest: usize) bool {
        for (positions, 0..) |pos, i| {
            if (i != moving_idx and pos == dest) return true;
        }
        return false;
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
                const next_cost = current_cost + distance;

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
