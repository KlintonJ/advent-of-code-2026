const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day6_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    // thought process:
    // I'll admit, I had to go look at some of discussion on the AoC subreddit
    // to get ideas for this; many posts/comments seemed to suggest
    // Manhattan distance trilateration is a good solution;
    //
    // I'm not super familiar w/ the technique, so the solution is based on my
    // reading from the following sources:
    // - https://cp-algorithms.com/geometry/manhattan-distance.html
    // - https://en.wikipedia.org/wiki/Taxicab_geometry
    //
    // I should be able to keep the adjacency list construction from p1 and just
    // move from running BFS on every node to only running it from the 3
    // reference lights provided by the puzzle (1, 2, 3);
    //
    // bfs() returns a dist map w/ the shortest distance from
    // it's starting node to every other reachable node;
    //
    // the puzzle says the wires from a regular grid, so these shortest path
    // distances should correspond to the Manhattan distances btwn lights;
    //
    // we can use the 3 ref coords and their distances to get possible coords
    // for any other light;
    //
    // According to my reading:
    // (x, y) are the unknown coords of light 2026, and they must satisfy the following:
    // - d1 == abs(x - 47) + abs(y - 30)
    // - d2 == abs(x - 29) + abs(y - 59)
    // - d3 == abs(x - 56) + abs(y - 35)
    //
    // -- update:
    // I ran it, but multiple candidate coords for 2026 are viable;
    //
    // however, we can use the 3 ref points to get possible coords for
    // every other light in the graph;
    //
    // for each light that isn't (1, 2, 3, 2026) we can get it's
    // distances from (1, 2, 3), run findCoords() w/ those
    // distances, and check how many coord candidates it
    // produces;
    //
    // if a light has >1 possible coords, we skip it, but if it has 
    // exactly 1, we know its coords and can use it as an extra
    // ref point;
    // 
    // we run bfs() from that additional ref point and get its dist
    // to 2026, the use that and the known coords to eliminate any
    // imcompatible target candidate coords;
    //
    // we can repeat w/ other uniquely located lights until only a
    // single candidate coord is left for light 2026
       
    var adj_list = std.AutoHashMap(NodeId, std.ArrayList(NodeId)).init(arena);

    // construct graph
    var line_iter = std.mem.tokenizeAny(u8, input[0..], "\n");
    while (line_iter.next()) |line| {
        // anything before "-" is the src NodeId
        const dash_idx = std.mem.find(u8, line, "-") orelse return error.NoDashPresent;
        const src_id = try std.fmt.parseUnsigned(NodeId, line[0..dash_idx], 10);
        // - if existing: no change and can update in next loop;
        // - if not: undefined value at value_ptr, which will
        //   get updated in the next loop
        const src_entry = try adj_list.getOrPut(src_id); // create src
        if (!src_entry.found_existing) {
            src_entry.value_ptr.* = .empty;
        }

        // anything after "-" is the comma separated list of neighbors,
        // which are themselves NodeIds
        var neighbor_iter = std.mem.tokenizeAny(u8, line[dash_idx + 1 ..], ",");
        while (neighbor_iter.next()) |neighbor_raw| {
            const neighbor_id = try std.fmt.parseUnsigned(NodeId, neighbor_raw, 10);
            const neighbor_entry = try adj_list.getOrPut(neighbor_id); // create neighbor
            if (!neighbor_entry.found_existing) {
                neighbor_entry.value_ptr.* = .empty;
            }
            
            const src_list = adj_list.getPtr(src_id).?;
            const neighbor_list = adj_list.getPtr(neighbor_id).?;

            // undirected, so connect both
            try src_list.append(arena, neighbor_id); // src->neighbor
            try neighbor_list.append(arena, src_id); // neighbor->src
        }
    }

    var distances_from_1 = try bfs(arena, 1, &adj_list);
    defer distances_from_1.deinit();
    
    var distances_from_2 = try bfs(arena, 2, &adj_list);
    defer distances_from_2.deinit();
    
    var distances_from_3 = try bfs(arena, 3, &adj_list);
    defer distances_from_3.deinit();

    var target_candidates = try findCoords(
        arena,
        distances_from_1.get(2026).?,
        distances_from_2.get(2026).?,
        distances_from_3.get(2026).?,
    );
    defer target_candidates.deinit(arena);
    
    var node_id_iter = adj_list.keyIterator();
    while (node_id_iter.next()) |node_id| {
        if (node_id.* == 1 or node_id.* == 2 or node_id.* == 3 or node_id.* == 2026) continue;

        var node_candidates = try findCoords(
            arena,
            distances_from_1.get(node_id.*).?,
            distances_from_2.get(node_id.*).?,
            distances_from_3.get(node_id.*).?,
        );
        defer node_candidates.deinit(arena);

        if (node_candidates.items.len == 0) return error.NoCoordinateSolution;

        if (node_candidates.items.len == 1) {
            const extra_ref_coord = node_candidates.items[0];

            const distances_from_extra = try bfs(arena, node_id.*, &adj_list);
            const dist_to_target = distances_from_extra.get(2026) orelse return error.LightNotReachable;

            var write_idx: usize = 0;
            for (target_candidates.items) |candidate| {
                const candidate_distance = manhattanDist(
                    candidate.x,
                    candidate.y,
                    extra_ref_coord.x,
                    extra_ref_coord.y,
                );

                if (candidate_distance == dist_to_target) {
                    target_candidates.items[write_idx] = candidate;
                    write_idx += 1;
                }
            }
            target_candidates.items.len = write_idx;
            
            if (target_candidates.items.len == 0) return error.NoCoordinateSolution;
            if (target_candidates.items.len == 1) break;
        }
    }

    if (target_candidates.items.len != 1) {
        for (target_candidates.items) |candidate| {
            std.log.err("Candidate: ({d}, {d})\n", .{candidate.x, candidate.y});
        }
        return error.Ambiguity;
    }

    const answer = target_candidates.items[0];
    std.debug.print("Light ID 2026's coords: ({d}, {d})\n", .{answer.x, answer.y});
}

const NodeId = u64;

fn bfs(
    allocator: Allocator,
    start_id: NodeId,
    adj_list: *const std.AutoHashMap(NodeId, std.ArrayList(NodeId)),
) !std.AutoHashMap(NodeId, usize) {
    var distances = std.AutoHashMap(NodeId, usize).init(allocator);
    errdefer distances.deinit();

    try distances.put(start_id, 0);

    var queue = try std.Deque(NodeId).initCapacity(allocator, 1);
    defer queue.deinit(allocator);

    try queue.pushBack(allocator, start_id); // enqueue starting_node

    while (queue.popFront()) |current_id| {
        const current_distance = distances.get(current_id).?;
        const current_neighbors = adj_list.get(current_id) orelse return error.UnknownNode;

        for (current_neighbors.items) |neighbor_id| {
            if (distances.contains(neighbor_id)) continue;

            // overwrites if existing
            try distances.put(neighbor_id, current_distance + 1);

            try queue.pushBack(allocator, neighbor_id); // enqueue neighbor_id
        }
    }

    return distances;
}

fn absDiff(a: isize, b: isize) usize {
    return
        if (a >= b)
            @intCast(a - b)
        else
            @intCast(b - a);
}

fn manhattanDist(x1: isize, y1: isize, x2: isize, y2: isize) usize {
    return absDiff(x1, x2) + absDiff(y1, y2);
}

const Coord = struct {
    x: isize,
    y: isize,
};

fn findCoords(
    allocator: Allocator,
    d1: usize,
    d2: usize,
    d3: usize,
) !std.ArrayList(Coord) {
    var candidates = std.ArrayList(Coord).empty;

    const d1_signed: isize = @intCast(d1);

    const x_min = 47 - d1_signed;
    const x_max = 47 + d1_signed;

    var x = x_min;
    while (x <= x_max) : (x += 1) {
        const remaining_y_dist = d1_signed - @as(isize, @intCast(absDiff(x, 47)));

        const candidate_y_vals = [2]isize{
            (30 + remaining_y_dist),
            (30 - remaining_y_dist),
        };

        for (candidate_y_vals) |y| {
            if (
                manhattanDist(x, y, 29, 59) == d2 and
                manhattanDist(x, y, 56, 35) == d3
            ) {
                try candidates.append(allocator, .{.x = x, .y = y});
            }

            if (remaining_y_dist == 0) break; // only test y once
        }
    }

    return candidates;
}
