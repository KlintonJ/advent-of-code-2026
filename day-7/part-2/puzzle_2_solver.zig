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
    // I guess I just got lucky on p1;
    //
    // I had to read some posts/comments on the AoC subreddit
    // to get the idea for this, as p2's constraints essentially
    // broke the system that I set up for p1;
    //
    // I kept much of the general parsing logic, but now am modeling
    // in terms of a linear system and solving it via Gauss-Jordan
    // Elimination
    //
    // coords are a vector now, Unknown is now Constraint, which
    // describes instructions regardless of whether their coords
    // are known (Constraint.absolute, relative, midpoint);
    //
    // known/unknown were scrapped in favor of putting all instructions
    // into a collection of Constraints (representing rows);
    //
    // for this matrix modeling:
    // - an instruction is a row describing the relationship
    //   between locations
    // - each row contains:
    //      - 1 coefficient per location
    //      - 2D coord vec for the known offset
    // 
    // for:
    // - absolute location, e.g.: "A is at 100, 200"
    //      - A = [100, 200]
    //      - so the row has:
    //          - A coefficients: +1
    //          - coords: [100, 200]
    // - relative location, e.g.: B is +17, -8 from A
    //      - B - A = [17, -8]
    //      - so the row has:
    //          - A coefficients: -1
    //          - B coefficients: +1
    //          - offset: [17, -8]
    // - midpoint, e.g.: Z is between A and B
    //      - 2 * Z - A - b = [0, 0]
    //      - so the row has:
    //          - A coefficients: -1
    //          - B coefficients: -1
    //          - Z coefficients: +2
    //          - offset: [0, 0]
    // 
    // we end up will a large matrix;
    //
    // coefficients | [x,y] entries (as vectors, operated on as one unit)
    //
    // for getting to RREF we can:
    // - swap 2 rows
    // - scale a row
    // - subtract a multiple of a row from another
    //
    // to reach RREF we use partial pivoting;
    // for each column, select the largest coefficient
    // below the current pivot row as the pivot; if no usable pivots,
    // skip the col (variable is free); otherwise, swap the rows as
    // needed, normalize the pivot row, and eliminate that col from
    // every other row;
    //
    // for X's coords to be known, it needs to have a uniquely determined
    // solution, so after elimination we check for system inconsistency
    // (zero coefficients w/ a non-zero rhs), and identify whether the
    // target variable (X in this case) has a pivot; if so, we check
    // that it doesn't depend on any free variables

    var constraints = std.ArrayList(Constraint).empty;
    var location_indices = std.StringHashMap(usize).init(arena);
    var location_names = std.ArrayList([]const u8).empty;

    var line_iter = std.mem.tokenizeAny(u8, input[0..], "\n");
    while (line_iter.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");

        if (std.mem.find(u8, line, "is at")) |idx| {
            const comma_idx = std.mem.find(u8, line, ",") orelse return error.InvalidLine;
            const x_raw = line[idx + 6 .. comma_idx];
            // will parse the +/- for us
            const x = try std.fmt.parseFloat(f64, x_raw);
            const y = try std.fmt.parseFloat(f64, line[comma_idx + 1 ..]);

            const node_id = line[0 .. idx - 1];

            const absolute: Constraint = .{
                .absolute = .{
                    .id = node_id,
                    .coord = .{ x, y },
                },
            };

            try constraints.append(arena, absolute);
            continue;
        }

        if (std.mem.find(u8, line, "from")) |idx| {
            const is_idx = std.mem.find(u8, line, "is") orelse return error.InvalidLine;
            const node_id = line[0 .. is_idx - 1];

            const comma_idx = std.mem.find(u8, line, ",") orelse return error.InvalidLine;
            const x_dist_raw = line[is_idx + 3 .. comma_idx];
            const x = try std.fmt.parseFloat(f64, x_dist_raw);
            const y_dist_raw = line[comma_idx + 1 .. idx - 1];
            const y = try std.fmt.parseFloat(f64, y_dist_raw);

            const relative_to = std.mem.trim(u8, line[idx + 5 ..], " \t\r");

            const relative: Constraint = .{
                .relative = .{
                    .id = node_id,
                    .relative_to = relative_to,
                    .offset = .{ x, y },
                }
            };

            try constraints.append(arena, relative);
            continue;
        }

        if (std.mem.find(u8, line, "is between")) |idx| {
            const node_id = line[0 .. idx - 1];

            const and_idx = std.mem.find(u8, line, "and") orelse return error.InvalidLine;
            const a = std.mem.trim(u8, line[idx + 10 .. and_idx - 1], " \t");
            const b = std.mem.trim(u8, line[and_idx + 3 ..], " \t");

            const midpoint: Constraint = .{
                .midpoint = .{
                    .id = node_id,
                    .a = a,
                    .b = b,
                },
            };
            
            try constraints.append(arena, midpoint);
            continue;
        }
    }

    for (constraints.items) |constraint| {
        switch (constraint) {
            .absolute => |abs| {
                _ = try getOrInsertLocation(
                    arena,
                    &location_indices,
                    &location_names,
                    abs.id,
                );
            },

            .relative => |rel| {
                _ = try getOrInsertLocation(
                    arena,
                    &location_indices,
                    &location_names,
                    rel.id,
                );

                _ = try getOrInsertLocation(
                    arena,
                    &location_indices,
                    &location_names,
                    rel.relative_to,
                );
            },

            .midpoint => |mid| {
                _ = try getOrInsertLocation(
                    arena,
                    &location_indices,
                    &location_names,
                    mid.id,
                );

                _ = try getOrInsertLocation(
                    arena,
                    &location_indices,
                    &location_names,
                    mid.a,
                );

                _ = try getOrInsertLocation(
                    arena,
                    &location_indices,
                    &location_names,
                    mid.b,
                );
            },
        }
    }

    const row_count = constraints.items.len;
    const col_count = location_names.items.len;
    
    const coefficients = try arena.alloc(f64, row_count * col_count);
    @memset(coefficients, 0.0);

    const rhs = try arena.alloc(Coord, row_count);
    @memset(rhs, @as(Coord, @splat(0.0)));

    var system = LinearSystem{
        .row_count = row_count,
        .col_count = col_count,
        .coefficients = coefficients,
        .rhs = rhs,
    };

    for (constraints.items, 0..) |constraint, row| {
        switch (constraint) {
            .absolute => |abs| {
                // no points are listed w/ prepended nums, so
                // all coefficients are 1.0
                
                const a_idx = location_indices.get(abs.id).?;
                
                system.cell(row, a_idx).* = 1.0;
                system.rhs[row] = abs.coord;
            },
            
            .relative => |rel| {
                // e.g.:
                // B is +17,-8 from A
                // becomes
                // B - A = (17, -8)

                const a_idx = location_indices.get(rel.id).?;
                const b_idx = location_indices.get(rel.relative_to).?;
                
                system.cell(row, a_idx).* += 1.0;
                system.cell(row, b_idx).* -= 1.0;
                system.rhs[row] = rel.offset;
            },
            
            .midpoint => |mid| {
                // e.g.:
                // C is between A and B
                // becomes
                // 2C - A - B = (0, 0)

                const a_idx = location_indices.get(mid.a).?;
                const b_idx = location_indices.get(mid.b).?;
                const c_idx = location_indices.get(mid.id).?;

                system.cell(row, c_idx).* += 2.0;
                system.cell(row, a_idx).* -= 1.0;
                system.cell(row, b_idx).* -= 1.0;
                system.rhs[row] = @splat(0.0); 
            },
        }
    }

    const pivot_columns = try gaussJordan(arena, &system);

    try checkConsistency(&system);

    const x_col = location_indices.get("X") orelse return error.MissingX;

    const x_coords = try findUniqueVariable(
        arena,
        &system,
        pivot_columns,
        x_col,
    );

    // puzzle expects integer coords
    std.debug.print("X: ({d}, {d})\n", .{@round(x_coords[0]), @round(x_coords[1])});
}

const epsilon: f64 = 1e-10;

const Coord = @Vector(2, f64);

const Constraint = union(enum) {
    absolute: struct {
        id: []const u8,
        coord: Coord,
    },

    relative: struct {
        id: []const u8,
        relative_to: []const u8,
        offset: Coord,
    },

    midpoint: struct {
        id: []const u8,
        a: []const u8,
        b: []const u8,
    },
};

const LinearSystem = struct {
    row_count: usize,
    col_count: usize,

    // coefficient matrix: row_count * col_count
    coefficients: []f64,

    // augmented values
    rhs: []Coord,

    fn cell(
        self: *LinearSystem,
        row: usize,
        col: usize,
    ) *f64 {
        return &self.coefficients[row * self.col_count + col];
    }

    fn get(
        self: *const LinearSystem,
        row: usize,
        col: usize,
    ) f64 {
        return self.coefficients[row * self.col_count + col];
    }

    fn swapRows(
        self: *LinearSystem,
        a: usize,
        b: usize,
    ) void {
        if (a == b) return;

        for (0..self.col_count) |col| {
            const tmp = self.cell(a, col).*;
            self.cell(a, col).* = self.cell(b, col).*;
            self.cell(b, col).* = tmp;
        }

        const tmp_rhs = self.rhs[a];
        self.rhs[a] = self.rhs[b];
        self.rhs[b] = tmp_rhs;
    }
};

fn gaussJordan(allocator: Allocator, system: *LinearSystem) ![]usize {
    const max_pivots = @min(system.row_count, system.col_count);

    const pivot_columns = try allocator.alloc(usize, max_pivots);

    var pivot_count: usize = 0;
    var pivot_row: usize = 0;

    // search cols from l->r
    for (0..system.col_count) |col| {
        if (pivot_row >= system.row_count) break;

        // partial pivoting;
        // find the largest absolute coefficient
        // in this col at or below pivot_row
        var best_row = pivot_row;
        var best_abs: f64 = 0.0;

        for (pivot_row..system.row_count) |r| {
            const magnitude = @abs(system.get(r, col));

            if (magnitude > best_abs) {
                best_abs = magnitude;
                best_row = r;
            }
        }

        // this col has no usable pivot;
        // it will correspond to a free var
        if (best_abs <= epsilon) continue;

        // move the selected pivot into pos
        system.swapRows(pivot_row, best_row);

        // normalize the pivot row
        const pivot = system.get(pivot_row, col);

        for (0..system.col_count) |c| {
            var value = system.get(pivot_row, c) / pivot;

            if (c != col and @abs(value) <= epsilon) {
                value = 0.0;
            }
            
            system.cell(pivot_row, c).* = value;
        }
        
        // normalize the coords
        system.rhs[pivot_row] /= @as(Coord, @splat(pivot));

        // avoid fp residue in the pivot itself
        system.cell(pivot_row, col).* = 1.0;

        // eliminate this col from every other row
        for (0..system.row_count) |r| {
            if (r == pivot_row) continue;

            const factor = system.get(r, col);

            if (@abs(factor) <= epsilon) {
                system.cell(r, col).* = 0.0;
                continue;
            }

            for (0..system.col_count) |c| {
                var value = system.get(r, c) - factor * system.get(pivot_row, c);

                if (@abs(value) <= epsilon) {
                    value = 0.0;
                }

                system.cell(r, c).* = value;
            }

            system.rhs[r] -= @as(Coord, @splat(factor)) * system.rhs[pivot_row];

            // eliminate any fp residue
            system.cell(r, col).* = 0.0;
        }

        pivot_columns[pivot_count] = col;
        pivot_count += 1;

        pivot_row += 1;
    }

    return pivot_columns[0..pivot_count];
}

fn checkConsistency(system: *const LinearSystem) !void {
    for (0..system.row_count) |r| {
        var coefficients_are_zero = true;

        for (0..system.col_count) |c| {
            if (@abs(system.get(r, c)) > epsilon) {
                coefficients_are_zero = false;
                break;
            }
        }

        if (!coefficients_are_zero) continue;

        const rhs = system.rhs[r];

        const rhs_is_zero =
            @abs(rhs[0]) <= epsilon and
            @abs(rhs[1]) <= epsilon;

        if (!rhs_is_zero) return error.InconsistentSystem;
    }
}

fn findUniqueVariable(
    allocator: Allocator,
    system: *const LinearSystem,
    pivot_columns: []const usize,
    target_col: usize,
) !Coord {
    // record which cols have privots
    const is_pivot = try allocator.alloc(bool, system.col_count);
    defer allocator.free(is_pivot);

    @memset(is_pivot, false);

    var target_row: ?usize = null;

    // pivot row corresponds to the pos in pivot_columns
    for (pivot_columns, 0..) |col, row| {
        is_pivot[col] = true;

        if (col == target_col) {
            target_row = row;
        }
    }

    // no pivot means the target var is free
    const row = target_row orelse return error.VariableIsFree;

    // a pivot var is only uniquely determined if its
    // equation doesn't depend on any free vars
    for (0..system.col_count) |col| {
        if (is_pivot[col]) continue;

        if (@abs(system.get(row, col)) > epsilon) {
            return error.VariableNotUnique;
        }
    }

    return system.rhs[row];
}

fn getOrInsertLocation(
    allocator: Allocator,
    indices: *std.StringHashMap(usize),
    names: *std.ArrayList([]const u8),
    id: []const u8,
) !usize {
    if (indices.get(id)) |existing| {
        return existing;
    }

    const new_idx = names.items.len;

    try indices.put(id, new_idx);
    try names.append(allocator, id);

    return new_idx;
}


