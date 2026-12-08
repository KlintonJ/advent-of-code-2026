const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day7_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    // thought process:
    // model point coords w/ a Coord stuct w/ x&y fields;
    //
    // model known points w/ a StringHashMap(Coord);
    //
    // model unknown coords w/ a queue of Unknown, where
    // Unknown is a union whose variants model the two
    // types of unknown point: unknown that is between
    // 2 points, and unknown that is a given dist from
    // another point;
    //
    // we'll have:
    // known = std.StringHashMap(Coord)
    // Unknown = union(unknown_with_dist, unknown_with_btwn)
    // unknown = std.Deque(Unknown)
    //
    // parse and classify all the points;
    //
    // the puzzle says some inputs are irrelevant, so
    // it is likely some unknowns cannot be solved for;
    //
    // we'll attempt to resolve unknowns until unknown
    // is empty (manually breaking out of the resolution
    // loop if the number of unsuccessful attempts ==
    // the length of unknown);
    //
    // for resolution, we'll dequeue an unknown point,
    // detect the variant, and:
    // - if unknown_with_dist:
    //      - if the reference point's coords are known:
    //          - get the now known x by adding known's x to unknown's x distance;
    //          - get the nown known y by adding known's y to unknown's y distance;
    //          - put the now known point and it's coords into known
    //      - else enqueue the unknown point again,
    //        check the num of unsuccessful attempts,
    //        and break the inner or outer loop based
    //        on whether num >= unknown len
    // - else unknown in between 2 points:
    //      - if p1 is known:
    //          - if p2 is known:
    //              - calculate known 1 and 2, and their x's and y's
    //              - the coord for the now known point is the midpoint
    //                between known 1 and 2
    //              - put the now known point and its coords into known
    //          - else enqueue the unknown point again,
    //            check the num of unsuccessful attempts,
    //            and break the inner or outer loop based
    //            on whether num >= unknown len
    //      - else enqueue the unknown point again,
    //        check the num of unsuccessful attempts,
    //        and break the inner or outer loop based
    //        on whether num >= unknown len
    // 
    // atp all the points needed to find the shovel must be known;
    // OPTIM: (idea for later) we could likely just parse which points are needed
    // to find shovel beforehand, loop until both of those are known, and then
    // calc shovel as normal
    //
    // the line describing the shovel location is in the same form
    // as an Unknown.unknown_with_btwn;
    //
    // get known point a and b; and their x's and y's;
    //
    // the shovel location is the midpoint between known a an b
        
    const Dist = Coord;

    const Unknown = union(enum) {
        unknown_with_dist: UnknownWithDist,
        unknown_with_btwn: UnknownWithBetween,

        const UnknownWithDist = struct {
            node_id: []const u8,
            dist_from_relative: Dist,
            relative_to: []const u8,
        };

        const UnknownWithBetween = struct {
            node_id: []const u8,
            a: []const u8,
            b: []const u8,
        };
    }; 

    // both known and unknown may contain relevant *and*
    // irrelevant entries
    var known = std.StringHashMap(Coord).init(arena);
    var unknown = std.Deque(Unknown).empty;
    var shovel: ?[]const u8 = null;

    var line_iter = std.mem.tokenizeAny(u8, input[0..], "\n");
    while (line_iter.next()) |line| {
        if (std.mem.startsWith(u8, line, "SHOVEL")) {
            if (shovel != null) return error.MoreThanOneShovel;
            shovel = line;
            continue;
        }

        if (std.mem.find(u8, line, "is at")) |idx| {
            const comma_idx = std.mem.find(u8, line, ",") orelse return error.InvalidLine;
            const x_raw = line[idx + 6 .. comma_idx];
            // will parse the +/- for us
            const x = try std.fmt.parseInt(isize, x_raw, 10);
            const y = try std.fmt.parseInt(isize, line[comma_idx + 1 ..], 10);
            
            // (point name, coords)
            try known.put(line[0 .. idx - 1], .{.x = x, .y = y});
            continue;
        }

        if (std.mem.find(u8, line, "from")) |idx| {
            const is_idx = std.mem.find(u8, line, "is") orelse return error.InvalidLine;
            const node_id = line[0 .. is_idx - 1];
            
            const comma_idx = std.mem.find(u8, line, ",") orelse return error.InvalidLine;
            const x_dist_raw = line[is_idx + 3 .. comma_idx];
            const x = try std.fmt.parseInt(isize, x_dist_raw, 10);
            const y_dist_raw = line[comma_idx + 1 .. idx - 1];
            const y = try std.fmt.parseInt(isize, y_dist_raw, 10);
            const dist_from_relative: Dist = .{ .x = x ,.y = y };
            
            const relative_to = line[idx + 5 ..];

            try unknown.pushBack(arena, .{
                .unknown_with_dist = .{
                    .node_id = node_id,
                    .dist_from_relative = dist_from_relative,
                    .relative_to = relative_to,
                }
            });
            continue;
        }

        if (std.mem.find(u8, line, "is between")) |idx| {
            const node_id = line[0 .. idx - 1];

            const and_idx = std.mem.find(u8, line, "and") orelse return error.InvalidLine;
            const a = std.mem.trim(u8, line[idx + 10 .. and_idx - 1], " \t");
            const b = std.mem.trim(u8, line[and_idx + 3 ..], " \t");

            try unknown.pushBack(arena, .{
                .unknown_with_btwn = .{
                    .node_id = node_id,
                    .a = a,
                    .b = b,
                }
            });
            continue;
        }
    }

    if (shovel == null) return error.NoShovelLineFound;

    var attempts_without_progress: usize = 0;
    outer: while (unknown.len > 0) {
        while (unknown.popFront()) |unknown_pt| {
            if (std.meta.activeTag(unknown_pt) == .unknown_with_dist) {
                const unknown_pt_extracted: Unknown.UnknownWithDist = switch (unknown_pt) {
                    .unknown_with_dist => |u| u,
                    else => unreachable,
                };

                if (known.getEntry(unknown_pt_extracted.relative_to)) |known_pt| {
                    const known_x = known_pt.value_ptr.x;
                    const known_y = known_pt.value_ptr.y;

                    const now_known_x = known_x + unknown_pt_extracted.dist_from_relative.x;
                    const now_known_y = known_y + unknown_pt_extracted.dist_from_relative.y;

                    try known.put(unknown_pt_extracted.node_id, .{.x = now_known_x, .y = now_known_y});
                    attempts_without_progress = 0;
                }
                else {
                    // if cannot be determined yet, push it back on;
                    // inefficient, but it will work for now
                    try unknown.pushBack(arena, unknown_pt);
                    attempts_without_progress += 1;

                    if (attempts_without_progress >= unknown.len) {
                        break :outer;
                    }
                    break;
                }
            }
            else {
                const unknown_pt_extracted: Unknown.UnknownWithBetween = switch (unknown_pt) {
                    .unknown_with_btwn => |u| u,
                    else => unreachable,
                };

                if (known.getEntry(unknown_pt_extracted.a)) |known_a| {
                    if (known.getEntry(unknown_pt_extracted.b)) |known_b| {
                        const known_a_x = known_a.value_ptr.x;
                        const known_a_y = known_a.value_ptr.y;
                        
                        const known_b_x = known_b.value_ptr.x;
                        const known_b_y = known_b.value_ptr.y;

                        const ab_midpoint = midpoint(known_a_x, known_b_x, known_a_y, known_b_y);

                        try known.put(unknown_pt_extracted.node_id, ab_midpoint);
                        attempts_without_progress = 0;
                    }
                    else {
                        // if cannot be determined yet, push it back on;
                        // inefficient, but it will work for now
                        try unknown.pushBack(arena, unknown_pt);
                        attempts_without_progress += 1;

                        if (attempts_without_progress >= unknown.len) {
                            break :outer;
                        }
                        break;
                    }
                }
                else {
                    // if cannot be determined yet, enqueue it again;
                    // inefficient, but it will work for now
                    try unknown.pushBack(arena, unknown_pt);
                    attempts_without_progress += 1;

                    if (attempts_without_progress >= unknown.len) {
                        break :outer;
                    }
                    break;
                }
            }
        }
    }

    const btwn_idx = std.mem.find(u8, shovel.?, "is between") orelse return error.InvalidLine;
    const and_idx = std.mem.find(u8, shovel.?, "and") orelse return error.InvalidLine;
    const a = std.mem.trim(u8, (shovel.?)[btwn_idx + 10 .. and_idx - 1], " \t");
    const b = std.mem.trim(u8, (shovel.?)[and_idx + 3 ..], " \n");

    // this cannot fail if this is solveable;
    // it is necessary for the shovel to be
    // able to be determined from only the
    // knowable points
    const known_a = known.get(a) orelse return error.Unsolveable;
    const known_b = known.get(b) orelse return error.Unsolveable;

    const known_a_x = known_a.x;
    const known_a_y = known_a.y;
    const known_b_x = known_b.x;
    const known_b_y = known_b.y;

    const shovel_location = midpoint(known_a_x, known_b_x, known_a_y, known_b_y);

    std.debug.print("Location of the shovel: ({d}, {d})\n", .{shovel_location.x, shovel_location.y});
}

const Coord = struct {
    x: isize,
    y: isize,
};

// WARN: divFloor() may be incorrect here
fn midpoint(
    x1: isize,
    x2: isize,
    y1: isize,
    y2: isize,
) Coord {
    return .{
        .x = @divFloor((x1 + x2), 2),
        .y = @divFloor((y1 + y2), 2),
    };
}
