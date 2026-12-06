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

    // thought process:
    // since we know the input is limited and a relatively small num of "buttons",
    // we'll just make a recursive sequence generator which is limited by the num
    // of "button presses" allowed (3 in this case);
    //
    // the generator fn can take in a HashSet w/ keys as u64 and append any new
    // number created from button sequence's (the three "presses") operate()
    // fns
    //
    // represent the different button types the puzzle defines w/ a union type, and
    // their operation with an operate() fn;
    // 
    // we can parse the button text, convert to Button, and append to an
    // ArrayList(Button);
    //
    // use the recursive sequence generator fn to generate all sequences of the
    // buttons from the input that can be reached w/ 3 presses, and thus
    // populating the reachable nums HashSet;
    //
    // add all the nums in the HashSet for the final output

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

    try generateAllSequencesLimited(
        arena,
        buttons.items,
        initial_input,
        3,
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
            const divisor = std.fmt.parseUnsigned(u64, input[1..], 10);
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
                    .b = try std.fmt.allocPrint(allocator, "{c}", .{input[idx + 2 ..]}),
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

fn generateAllSequencesLimited(
    allocator: Allocator,
    buttons: []const Button,
    current_input: []const u8,
    presses_remaining: usize,
    reachable: *std.AutoHashMap(u64, void),
) !void {
    if (presses_remaining == 0) return;

    for (buttons) |button| {
        const output = try button.operate(allocator, current_input);

        const value = try std.fmt.parseUnsigned(u64, output, 10);
        // put() updates the value for an existing key,
        // but this is functionally a HashSet so there
        // is no value, thus only keeping one copy
        // of the num
        try reachable.put(value, {});

        try generateAllSequencesLimited(
            allocator,
            buttons,
            output,
            presses_remaining - 1,
            reachable,
        );
    }
}

fn isDigits(input: []const u8) bool {
    if (input.len == 0) return false;

    for (input) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }

    return true;
}
