const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day4_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    var barcodes = std.ArrayList([]const u8).empty;
    defer barcodes.deinit(arena);

    var token_iter = std.mem.tokenizeScalar(u8, input, '\n');
    while (token_iter.next()) |token| {
        try barcodes.append(arena, token);
    }

    // though process:
    // arbitrary length, ordered sequences of requirements, the
    // elements of which are from a finite set of known variants;
    //
    // an instruction set (IS) repeater that knows an output length,
    // repeats the given instruction set up to that length, truncating
    // if necessary; penalizes the IS length;
    //
    // a line is a kind of "requirements sequence" that the output must
    // comply with;
    // 
    // 6 possible variants w/ '?' representing that that slot will take any
    // of the 6;
    //
    // we must accept an arbitrary length "requirements set" and provide
    // the shortest repeating pattern of permissible variants that can
    // produce a compliant output;
    //
    // each position in the repeating pattern represents a mask of
    // permissible variants
    //
    // final num should be the sum of all minimal IS lengths that comply with
    // corresponding requirements sequences
    
    var minimum_instructions: usize = 0;
    
    for (barcodes.items) |barcode| {
        const requirements = try arena.alloc(VariantMask, barcode.len);
        
        for (barcode, 0..) |req, i| {
            requirements[i] = try requirementMask(req);
        }

        const mis = try minimalInstructionSet(arena, requirements);
        
        minimum_instructions += mis.len;
    }

    std.debug.print("Minimal instructions: {d}", .{minimum_instructions});
}

const Variant = enum(u3) {
    r,
    o,
    y,
    g,
    b,
    v,

    fn fromChar(c: u8) !Variant {
        return switch (c) {
            'r' => .r,
            'o' => .o,
            'y' => .y,
            'g' => .g,
            'b' => .b,
            'v' => .v,
            else => {
                std.log.err("Unexpected char: {c}", .{c});
                return error.UnexpectedChar;
            },
        };
    }
};

// represent as a bitmask for easy set intersection operations
// w/ bitwise AND
const VariantMask = u8;
const all_variants: VariantMask = 0b0011_1111;

fn variantMask(variant: Variant) VariantMask {
    return @as(VariantMask, 1) << @intFromEnum(variant);
}

fn requirementMask(c: u8) !VariantMask {
    if (c == '?') return all_variants;

    return variantMask(try Variant.fromChar(c));
}

fn minimalInstructionSet(allocator: Allocator, requirements: []VariantMask) ![]VariantMask {
    if (requirements.len == 0) return error.ZeroLenRequirementsSet;
    
    for (requirements) |req| {
        if (req == 0) {
            return error.NoValidMinimalInstructionSet;
        }
    }

    const pattern_masks = try allocator.alloc(VariantMask, requirements.len);
    defer allocator.free(pattern_masks);

    var candidate_len: usize = 1;

    // try increasing candidate pattern lengths
    while (candidate_len <= requirements.len) : (candidate_len += 1) {
        @memset(pattern_masks[0..candidate_len], all_variants);

        var valid = true;

        for (requirements, 0..) |requirement, i| {
            const pattern_idx = i % candidate_len;

            pattern_masks[pattern_idx] &= requirement;

            if (pattern_masks[pattern_idx] == 0) {
                valid = false;
                break;
            }
        }

        if (valid) {
            const result = try allocator.alloc(VariantMask, candidate_len);
            @memcpy(result, pattern_masks[0..candidate_len]);
            return result;
        }
    }
    // should not be possible if every requirement has at least one
    // allowed variant
    unreachable;
}
