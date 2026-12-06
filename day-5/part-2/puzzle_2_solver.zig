const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    // read info from file
    const file = try Io.Dir.cwd().openFile(
        io,
        "../../inputs/day5_inputs.txt",
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);

    // .unlimited is fine bc we own the input file and know it's data is limited
    const input = try file_reader.interface.allocRemaining(arena, .unlimited);

    // though process:
    // p1 let us "cheat" w/ recursive DFS of Button sequences of permissible length bc
    // it limited the number of presses (the permissible length) and thus the state
    // space size
    //
    // w/ the number of presses requirement removed, it's better to avoid relying on the
    // call stack (exploration depth is no longer limited), so we'll use iterative DFS
    // to search a graph of display states instead;
    //
    // we can introduce a "visited" HashSet to keep us from only visiting a given
    // state more than once and a "stack" ArrayList to add new states to;
    //
    // also we limit intermediate states since the puzzle says the display itself
    // can only display up to 4 digits; it also techically says the buttons
    // themselves limit their actions if the result would have >4 digits, so we
    // should probably make the buttons do the work, but it's easier to limit
    // it at the search level for now lol
    
    var buttons_raw = std.ArrayList([]const u8).empty;
    
    var token_iter = std.mem.tokenizeAny(u8, input[0..], " \t\r\n");
    while (token_iter.next()) |raw_token| {
        const token = std.mem.trim(u8, raw_token, "[]");
        try buttons_raw.append(arena, token);
    }

    var buttons = std.ArrayList(Button).empty;
    for (buttons_raw.items) |raw_button| {
        try buttons.append(arena, try Button.fromString(arena, raw_button));
    }

    const initial_input = "0";
    var nums_reachable = std.AutoHashMap(u64, void).init(arena);
    try nums_reachable.put(0, {});

    try exploreAllDisplayStates(
        arena,
        buttons.items,
        initial_input,
        &nums_reachable,
    );

    var total: u64 = 0;
    var key_iter = nums_reachable.keyIterator();
    var idx: usize = 0;
    while (key_iter.next()) |num| : (idx += 1) {
        total = try std.math.add(u64, total, num.*);
    }

    std.debug.print("Total: {d}", .{total});
}

// everything is arena allocated, so no
// deinit fns needed for now
const Button = union(enum) {
    num: Num,
    mul_num: MulNum,
    div_num: DivNum,
    replace: Replace,
    oct: Octal,
    bksp: Bksp,

    // assumes that for any symbol and number combo button, the number
    // immediately follows the end of the symbol and that it is a
    // single digit
    fn fromString(allocator: Allocator, input: []const u8) !Button {
        if (std.mem.find(u8, input, "*")) |idx| {
            if (input[0] != '*' or !isDigits(input[1..])) {
                return error.InvalidMulButtonTxt;
            }
            return .{
                .mul_num = .{
                    .n = try std.fmt.allocPrint(allocator, "{s}", .{input[idx + 1 ..]}),
                },
            };
        }
        else if (std.mem.find(u8, input, "/")) |idx| {
            if (input[0] != '/' or !isDigits(input[1..])) {
                return error.InvalidDivButtonTxt;
            }
            const divisor = try std.fmt.parseUnsigned(u64, input[1..], 10);
            if (divisor == 0) return error.WouldProduceDivByZeroButton;
            return .{
                .div_num = .{
                    .n = try std.fmt.allocPrint(allocator, "{s}", .{input[idx + 1 ..]}),
                },
            };
        }
        // find() returns the idx of the first occurrence of
        // the first element of the needle
        else if (std.mem.find(u8, input, "->")) |idx| {
            // more restrictions likely apply, but this should
            // be sufficient for now
            if (
                !(input.len >= 4) or
                !isDigits(input[0..idx]) or
                !isDigits(input[idx + 2..])
            ) {
                return error.InvalidReplaceButtonTxt;
            }
            return .{
                .replace = .{
                    .a = try std.fmt.allocPrint(allocator, "{s}", .{input[0..idx]}),
                    .b = try std.fmt.allocPrint(allocator, "{s}", .{input[idx + 2 ..]}),
                },
            };
        }
        else if (std.mem.eql(u8, input, "oct")) {
            return .{ .oct = .{} };
        }
        else if (std.mem.eql(u8, input, "bksp")) {
            return .{ .bksp = .{} };
        }
        // must be a single num
        else {
            if (input.len != 1) return error.InvalidNumString;
            if (!std.ascii.isDigit(input[0])) return error.InvalidNumString;

            return .{
                .num = .{
                    .n = try std.fmt.allocPrint(allocator, "{s}", .{input}),
                },
            };
        }
    }

    fn operate(
        self: Button,
        allocator: Allocator,
        input: []const u8,
    ) ![]u8 {
        return switch (self) {
            inline else => |v| v.operate(allocator, input),
        };
    }

    const Num = struct {
        n: []const u8,

        fn operate(
            self: Num,
            allocator: Allocator,
            input: []const u8,
        ) ![]u8 {
            const prefix = if (std.mem.eql(u8, input, "0")) "" else input;

            const output = try allocator.alloc(u8, prefix.len + self.n.len);

            @memcpy(output[0..prefix.len], prefix);
            @memcpy(output[prefix.len..], self.n);

            return output;
        }
    };

    const MulNum = struct {
        n: []const u8,

        fn operate(
            self: MulNum,
            allocator: Allocator,
            input: []const u8,
        ) ![]u8 {
            const displayed_num = try std.fmt.parseUnsigned(u64, input, 10);
            const button_num = try std.fmt.parseUnsigned(u64, self.n, 10);

            const result_num = try std.math.mul(u64, displayed_num, button_num);

            return try std.fmt.allocPrint(allocator, "{d}", .{result_num});
        }
    };

    const DivNum = struct {
        n: []const u8,

        fn operate(
            self: DivNum,
            allocator: Allocator,
            input: []const u8,
        ) ![]u8 {
            const displayed_num = try std.fmt.parseUnsigned(u64, input, 10);
            const button_num = try std.fmt.parseUnsigned(u64, self.n, 10);

            const result_num = try std.math.divFloor(u64, displayed_num, button_num);
            
            return try std.fmt.allocPrint(allocator, "{d}", .{result_num});
        }
    };

    const Replace = struct {
        a: []const u8,
        b: []const u8,

        fn operate(
            self: Replace,
            allocator: Allocator,
            input: []const u8,
        ) ![]u8 {
            // nothing in the puzzle wording suggests this is illegal, so
            // we just return the input
            if (std.mem.find(u8, input, self.a) == null) {
                return std.fmt.allocPrint(allocator, "{s}", .{input});
            }
            if (self.a.len != 1 or self.b.len != 1) return error.InvalidReplacement;

            const output = try allocator.dupe(u8, input);

            for (output) |*c| {
                if (c.* == self.a[0]) {
                    c.* = self.b[0];
                }
            }

            return output;
        }
    };

    // ALT: data-less; could likely just be a fn???
    const Octal = struct {
        fn operate(
            self: Octal,
            allocator: Allocator,
            input: []const u8,
        ) ![]u8 {
            _ = self;
            const num = try std.fmt.parseUnsigned(u64, input, 10);
            return std.fmt.allocPrint(allocator, "{o}", .{num});
        }
    };

    // ALT: data-less; could likely just be a fn???
    const Bksp = struct {
        fn operate(
            self: Bksp,
            allocator: Allocator,
            input: []const u8,
        ) ![]u8 {
            _ = self;
            if (input.len == 0) return error.EmptyInput;
            
            if (std.mem.eql(u8, input, "0")) {
                return std.fmt.allocPrint(allocator, "0", .{});
            }

            if (input.len - 1 == 0) {
                return std.fmt.allocPrint(allocator, "0", .{});
            }

            return std.fmt.allocPrint(allocator, "{s}", .{input[0..input.len - 1]});
        }
    };
};

fn exploreAllDisplayStates(
    allocator: Allocator,
    buttons: []const Button,
    initial_input: []const u8,
    reachable: *std.AutoHashMap(u64, void),
) !void {
    var visited = std.StringHashMap(void).init(allocator);
    defer visited.deinit();

    var stack = std.ArrayList([]const u8).empty;
    defer stack.deinit(allocator);

    try visited.put(initial_input, {});
    try stack.append(allocator, initial_input);

    while (stack.pop()) |current_state| {
        for (buttons) |button| {
            const output = try button.operate(allocator, current_state);
            
            // limit intermediate states to 4 digits as well
            if (output.len > 4) continue;

            // skip states we've explored already
            if (visited.contains(output)) continue;

            try visited.put(output, {});

            const value = try std.fmt.parseUnsigned(u64, output, 10);
            try reachable.put(value, {});

            // explore this new state
            try stack.append(allocator, output);
        }
    }
}

fn isDigits(input: []const u8) bool {
    if (input.len == 0) return false;

    for (input) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }

    return true;
}
