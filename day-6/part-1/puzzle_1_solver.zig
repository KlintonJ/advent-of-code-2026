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
    
    // though process:
    // model the connections w/ a graph (adjacency list in this case), can use
    // std.AutoHashMap(NodeId, std.ArrayList(NodeId));
    //
    // the puzzle says "2-1 == 1-2", so we'll use undirected graph;
    //
    // calculate the graph center (which node has the smallest max dist to
    // every other node?);
    //
    // can do w/ BFS
   
    const NodeId = u64;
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

    var min_eccentricity: usize = std.math.maxInt(usize);
    var center_candidates = std.ArrayList(NodeId).empty;
    
    // calc the eccentricity for every node
    var node_iter = adj_list.iterator();
    while (node_iter.next()) |node| {
        const start_id = node.key_ptr.*;

        var distances = std.AutoHashMap(NodeId, usize).init(arena);
        defer distances.deinit();

        try distances.put(start_id, 0);

        var queue = try std.Deque(NodeId).initCapacity(arena, 1);
        defer queue.deinit(arena);

        try queue.pushBack(arena, start_id); // enqueue starting_node

        while (queue.popFront()) |current_id| {
            const current_distance = distances.get(current_id).?;
            const current_neighbors = adj_list.get(current_id) orelse return error.UnknownNode;

            for (current_neighbors.items) |neighbor_id| {
                if (distances.contains(neighbor_id)) continue;

                // overwrites if existing
                try distances.put(neighbor_id, current_distance + 1);

                try queue.pushBack(arena, neighbor_id); // enqueue neighbor_id
            }
        }

        // we assume the graph is connected
        if (distances.count() != adj_list.count()) return error.DisconnectedGraph;

        // eccentricity = max dist from start_id
        var current_eccentricity: usize = 0;

        // max(distances)
        var dist_iter = distances.iterator();
        while (dist_iter.next()) |node_and_dist| {
            current_eccentricity = @max(
                current_eccentricity,
                node_and_dist.value_ptr.*,
            );
        }

        // keep the node w/ min eccentricity
        if (current_eccentricity < min_eccentricity) {
            min_eccentricity = current_eccentricity;

            // a better center was found; discard prev candidates
            center_candidates.items.len = 0;
            try center_candidates.append(arena, start_id);
        }
        else if (current_eccentricity == min_eccentricity) {
            try center_candidates.append(arena, start_id);
        }
    }
    
    // should only be one
    std.debug.assert(center_candidates.items.len == 1);
    for (center_candidates.items) |center| {
        std.debug.print("Center: {d}\n", .{center});
    }
    std.debug.print("Minimum eccentricity: {d}\n", .{min_eccentricity});
}
