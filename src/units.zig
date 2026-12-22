//! Units mode: everyday conversions, grouped by category. Each category lives in its
//! own file under `units/`; this is the hub that names them, maps a category to its
//! table, and keeps the checks that only make sense across the whole mode.
//!
//! This mode is not an expression grammar — a quantity is one number plus the unit it
//! is read in, so the entry holds `10`, `10 km`, or `10 km to mi` and the selectors
//! supply what the entry does not. The grammar, the conversion formula and the number
//! rule are shared (`units/unit.zig`), so a quantity typed here reads exactly as it
//! does in Basic or Scientific.

const std = @import("std");
const core = @import("core.zig");

const length = @import("units/length.zig");
const area = @import("units/area.zig");
const volume = @import("units/volume.zig");
const mass = @import("units/mass.zig");
const speed = @import("units/speed.zig");
const temperature = @import("units/temperature.zig");
const time = @import("units/time.zig");
const data = @import("units/data.zig");
const angle = @import("units/angle.zig");
const pressure = @import("units/pressure.zig");
const energy = @import("units/energy.zig");
const power = @import("units/power.zig");

const units = @import("units/unit.zig");

pub const Unit = units.Unit;
pub const Pair = units.Pair;

pub const Category = enum {
    length,
    area,
    volume,
    mass,
    speed,
    temperature,
    time,
    data,
    angle,
    pressure,
    energy,
    power,
};

/// Display order, and the order the category selector is built in.
pub const categories = [_]Category{
    .length,
    .area,
    .volume,
    .mass,
    .speed,
    .temperature,
    .time,
    .data,
    .angle,
    .pressure,
    .energy,
    .power,
};

pub fn unitsOf(category: Category) []const Unit {
    return switch (category) {
        .length => &length.table,
        .area => &area.table,
        .volume => &volume.table,
        .mass => &mass.table,
        .speed => &speed.table,
        .temperature => &temperature.table,
        .time => &time.table,
        .data => &data.table,
        .angle => &angle.table,
        .pressure => &pressure.table,
        .energy => &energy.table,
        .power => &power.table,
    };
}

pub fn name(category: Category) [*:0]const u8 {
    return switch (category) {
        .length => length.name,
        .area => area.name,
        .volume => volume.name,
        .mass => mass.name,
        .speed => speed.name,
        .temperature => temperature.name,
        .time => time.name,
        .data => data.name,
        .angle => angle.name,
        .pressure => pressure.name,
        .energy => energy.name,
        .power => power.name,
    };
}

pub fn index(category: Category, text: []const u8) ?usize {
    return units.index(unitsOf(category), text);
}

pub fn symbol(category: Category, position: usize) [*:0]const u8 {
    return unitsOf(category)[position].symbol;
}

/// The pair each category opens on, so switching categories always starts on a pair
/// that exists in it.
pub fn defaults(category: Category) Pair {
    return switch (category) {
        .length => length.defaults,
        .area => area.defaults,
        .volume => volume.defaults,
        .mass => mass.defaults,
        .speed => speed.defaults,
        .temperature => temperature.defaults,
        .time => time.defaults,
        .data => data.defaults,
        .angle => angle.defaults,
        .pressure => pressure.defaults,
        .energy => energy.defaults,
        .power => power.defaults,
    };
}

pub const Resolved = struct { outcome: core.Outcome, category: Category, from: usize, to: usize };

pub fn evaluate(input: []const u8, category: Category, from: usize, to: usize) Resolved {
    const resolved = units.evaluate(unitsOf(category), input, from, to);
    return .{ .outcome = resolved.outcome, .category = category, .from = resolved.from, .to = resolved.to };
}

pub fn convert(quantity: f64, category: Category, from: usize, to: usize) core.Failure!f64 {
    return units.convert(unitsOf(category), quantity, from, to);
}

pub fn formatValue(number: f64, target: [*:0]const u8) core.Failure!core.Value {
    return units.formatValue(number, target);
}

/// Rewrites an entry as the swapped reading: the number and its unit move together to
/// the input side, so the entry becomes the number the result produced. The unit that
/// travelled with it is carried by the selectors, which are swapped separately, so the
/// entry keeps no notation of its own. An entry that produces no result (empty,
/// incomplete, or a diagnostic) returns null, so a swap never invents a reading.
pub fn rewriteSwap(input: []const u8, category: Category, from: usize, to: usize, alloc: std.mem.Allocator) ?[]const u8 {
    const query = std.mem.trim(u8, input, " \t\r\n");
    if (query.len == 0) return null;
    const table = unitsOf(category);
    if (from >= table.len or to >= table.len) return null;
    const resolved = evaluate(query, category, from, to);
    const value = switch (resolved.outcome) {
        .value => |v| v,
        else => return null,
    };
    const text = value.text();
    const space = std.mem.indexOfScalar(u8, text, ' ') orelse return null;
    return alloc.dupeSentinel(u8, text[0..space], 0) catch null;
}

/// The numeric part of a formatted result, which is everything before the space.
fn numeric(text: []const u8) ?f64 {
    const space = std.mem.indexOfScalar(u8, text, ' ') orelse return null;
    return std.fmt.parseFloat(f64, text[0..space]) catch null;
}

// Cross-category checks. The ground truths for each table live in that table's own
// file; these are the properties that only hold over the mode as a whole.

test "every unit pair in every category over the operand set" {
    const operands = [_][]const u8{ "0", "1", "-1", "2", "-2", "3", "-3", "4.25", "-4.25", "0.5", "-0.5", "0.1", "-0.1", "-40", "10", "-10", "123456789", "-987654321", "1e3", "-1e3", "1e-3", "1e15", "-1e15", "1e308", "1e-320" };
    var checked: usize = 0;
    for (categories) |category| {
        const table = unitsOf(category);
        // Every table needs a pair to convert between, or this coverage would be
        // vacuous.
        try std.testing.expect(table.len >= 2);
        // Every table's default pair must name units that exist in it.
        const pair = defaults(category);
        try std.testing.expect(pair.from < table.len);
        try std.testing.expect(pair.to < table.len);

        for (0..table.len) |from| for (0..table.len) |to| {
            for (operands) |text| {
                const quantity = std.fmt.parseFloat(f64, text) catch continue;
                const source = table[from];
                const target = table[to];
                // The expectation follows the same formula the mode uses, so a pair
                // applied in the wrong direction would fail here.
                const expected = (source.scale * quantity + source.offset - target.offset) / target.scale;
                const result = evaluate(text, category, from, to);
                try std.testing.expectEqual(category, result.category);
                try std.testing.expect(result.from == from);
                try std.testing.expect(result.to == to);
                if (!std.math.isFinite(expected)) {
                    try std.testing.expectEqual(@as(?core.Failure, error.Overflow), core.diagnosticKind(result.outcome));
                    continue;
                }
                try std.testing.expect(result.outcome == .value);
                const value = numeric(result.outcome.value.text()) orelse return error.TestUnexpectedResult;
                if (expected == 0) try std.testing.expectEqual(@as(f64, 0), value) else try std.testing.expectApproxEqRel(expected, value, 1e-13);
                checked += 1;
            }
        };
    }
    try std.testing.expect(checked > 18000);

    // Converting a quantity to the unit it is already in is the identity, the
    // strongest check that a pair is applied in the right direction.
    for (categories) |category| for (unitsOf(category), 0..) |unit, position| {
        const result = evaluate("7.5", category, position, position);
        try std.testing.expect(result.outcome == .value);
        try std.testing.expectApproxEqAbs(@as(f64, 7.5), numeric(result.outcome.value.text()).?, 1e-12);
        const printed = result.outcome.value.text();
        try std.testing.expectEqualStrings(std.mem.span(unit.symbol), printed[std.mem.indexOfScalar(u8, printed, ' ').? + 1 ..]);
    };
}

test "the display names and the category list agree" {
    // `main.zig` builds the category selector from `categories` and `name`, so a
    // category that is in the enum but not in the list would never be reachable.
    try std.testing.expectEqual(@as(usize, 12), categories.len);
    for (categories) |category| {
        const label = std.mem.span(name(category));
        try std.testing.expect(label.len > 0);
        try std.testing.expect(std.ascii.isAlphabetic(label[0]));
        try std.testing.expect(unitsOf(category).len > 0);
    }
    // The hub names each category in the same order as `name` reports it, checked by
    // the switch above; a wrong mapping would show a name for one table and convert
    // through another.
    try std.testing.expectEqualStrings("Length", std.mem.span(name(.length)));
    try std.testing.expectEqualStrings("Temperature", std.mem.span(name(.temperature)));
    try std.testing.expectEqual(@as(usize, 12), unitsOf(.data).len);
    try std.testing.expectEqual(@as(f64, 1.0), unitsOf(.length)[4].scale); // metre is the base
    try std.testing.expectEqual(@as(f64, 273.15), unitsOf(.temperature)[1].offset); // the affine case
}

test "direct entry, and typed units override the selectors" {
    // Nothing typed: the selectors decide the pair.
    const plain = evaluate("10", .length, index(.length, "km").?, index(.length, "mi").?);
    try std.testing.expect(plain.outcome == .value);
    try std.testing.expectEqualStrings("6.21371192237334 mi", plain.outcome.value.text());
    try std.testing.expectEqual(index(.length, "km").?, plain.from);
    try std.testing.expectEqual(index(.length, "mi").?, plain.to);

    // A typed unit overrides the selector it stands for, and only that one.
    const typed = evaluate("10 km to mi", .length, index(.length, "m").?, index(.length, "m").?);
    try std.testing.expect(typed.outcome == .value);
    try std.testing.expectEqualStrings("6.21371192237334 mi", typed.outcome.value.text());
    try std.testing.expectEqual(index(.length, "km").?, typed.from);
    try std.testing.expectEqual(index(.length, "mi").?, typed.to);

    const source_only = evaluate("10 km", .length, index(.length, "cm").?, index(.length, "yd").?);
    try std.testing.expect(source_only.outcome == .value);
    try std.testing.expectEqual(index(.length, "km").?, source_only.from);
    try std.testing.expectEqual(index(.length, "yd").?, source_only.to);

    // A negative quantity is meaningful here, since a temperature can be below zero.
    const negative = evaluate("-40 f to c", .temperature, index(.temperature, "k").?, index(.temperature, "r").?);
    try std.testing.expect(negative.outcome == .value);
    try std.testing.expectEqualStrings("-40 c", negative.outcome.value.text());
    try std.testing.expectEqual(index(.temperature, "f").?, negative.from);

    // Case-insensitive, as in the other modes.
    try std.testing.expectEqualStrings("6.21371192237334 mi", evaluate("10 KM to MI", .length, 4, 9).outcome.value.text());

    // Every unit is reachable by typing it, in its own category.
    for (categories) |category| {
        const pair = defaults(category);
        for (unitsOf(category)) |unit| {
            const alloc = std.testing.allocator;
            const input = std.fmt.allocPrint(alloc, "1 {s} to {s}", .{ std.mem.span(unit.symbol), std.mem.span(unit.symbol) }) catch return error.TestUnexpectedResult;
            defer alloc.free(input);
            const result = evaluate(input, category, pair.from, pair.to);
            try std.testing.expect(result.outcome == .value);
            try std.testing.expectEqual(index(category, std.mem.span(unit.symbol)), result.from);
            try std.testing.expectEqual(index(category, std.mem.span(unit.symbol)), result.to);
        }
    }

    // A unit is never reachable from another category, so the hub's mapping is the
    // only thing that decides which table a typed name resolves against.
    try std.testing.expect(index(.mass, "km") == null);
    try std.testing.expect(index(.angle, "min") == null);
    try std.testing.expect(index(.length, "hp") == null);
    try std.testing.expect(index(.energy, "bit") == null);

    // The whole path is stable: a result read back in the unit it was printed in
    // converts to itself.
    const printed = plain.outcome.value.text();
    const back = evaluate(printed, .length, index(.length, "mi").?, index(.length, "mi").?);
    try std.testing.expect(back.outcome == .value);
    try std.testing.expectEqualStrings(printed, back.outcome.value.text());
}

test "every outcome class in units mode" {
    for ([_][]const u8{ "", " ", "\t" }) |input| try std.testing.expect(evaluate(input, .length, 4, 9).outcome == .incomplete);
    for ([_][]const u8{"10 km to"}) |input| {
        const result = evaluate(input, .length, 4, 9);
        try std.testing.expect(result.outcome == .diagnostic);
        try std.testing.expectEqual(error.Incomplete, result.outcome.diagnostic.kind);
        try std.testing.expect(result.outcome.diagnostic.position <= input.len);
    }
    // A typed name that is not a unit of the category in use is unknown, in either
    // position.
    const partial = evaluate("10 km to min", .length, 4, 9);
    try std.testing.expect(partial.outcome == .diagnostic);
    try std.testing.expectEqual(error.UnknownUnit, partial.outcome.diagnostic.kind);
    try std.testing.expect(partial.outcome.diagnostic.position <= 11);

    const cases = [_]struct { input: []const u8, category: Category, kind: core.Failure }{
        .{ .input = "km", .category = .length, .kind = error.Syntax }, // a unit alone is not a quantity
        .{ .input = "10 km + 2", .category = .length, .kind = error.Syntax }, // no operators in this grammar
        .{ .input = "10 km, mi", .category = .length, .kind = error.Syntax },
        .{ .input = "10 km mi", .category = .length, .kind = error.Syntax }, // the target needs `to`
        .{ .input = "10 to mi", .category = .length, .kind = error.Syntax }, // `to` needs the unit it converts from
        .{ .input = "+", .category = .length, .kind = error.Syntax }, // a sign with nothing after it
        .{ .input = "10 km to", .category = .length, .kind = error.Incomplete },
        .{ .input = ".", .category = .length, .kind = error.NumberFormat },
        .{ .input = "1..2", .category = .length, .kind = error.NumberFormat },
        .{ .input = "$10", .category = .length, .kind = error.NumberFormat },
        .{ .input = "10 km to junk", .category = .length, .kind = error.UnknownUnit },
        .{ .input = "10 junk", .category = .length, .kind = error.UnknownUnit },
        .{ .input = "10 km", .category = .mass, .kind = error.UnknownUnit }, // `km` is not a mass unit
        .{ .input = "10 min", .category = .angle, .kind = error.UnknownUnit }, // `min` is not an angle unit
        .{ .input = "rm", .category = .length, .kind = error.Syntax }, // a name where a quantity belongs
        .{ .input = "1e309", .category = .length, .kind = error.Overflow },
        .{ .input = "1e308 km", .category = .length, .kind = error.Overflow }, // 1e308 km in nm overflows
    };
    for (cases) |case| {
        const pair = defaults(case.category);
        const result = evaluate(case.input, case.category, pair.from, pair.to);
        try std.testing.expect(result.outcome == .diagnostic);
        try std.testing.expectEqual(case.kind, result.outcome.diagnostic.kind);
        try std.testing.expect(result.outcome.diagnostic.position <= case.input.len);
    }

    // An out-of-range selector position is refused rather than read past the table.
    const table = unitsOf(.angle);
    try std.testing.expectEqual(@as(usize, 6), table.len);
    try std.testing.expectEqual(error.UnknownUnit, convert(1, .angle, table.len, 0));
    try std.testing.expectEqual(error.UnknownUnit, convert(1, .angle, 0, table.len));

    // A quantity that overflows the target unit is a diagnostic, not an infinity.
    const huge = evaluate("1e308", .length, index(.length, "km").?, index(.length, "nm").?);
    try std.testing.expect(huge.outcome == .diagnostic);
    try std.testing.expectEqual(error.Overflow, huge.outcome.diagnostic.kind);

    const long = @as([513]u8, @splat('1'));
    try std.testing.expectEqual(error.Limit, evaluate(&long, .length, 4, 9).outcome.diagnostic.kind);

    // A units input is at most four tokens — quantity, source unit, `to`, target unit —
    // so the token guard is unreachable in this grammar and the length guard is the only
    // limit a units input can reach. A run of names under the cap therefore parses and is
    // refused as an unknown unit, not as too complex.
    const long_names = [_]u8{'1'} ++ @as([300]u8, @splat('m')) ++ [_]u8{ ' ', 't', 'o', ' ', 'm' };
    try std.testing.expect(long_names.len <= core.input_limit); // inside the length cap, so it parses
    try std.testing.expectEqual(error.UnknownUnit, evaluate(&long_names, .length, 4, 4).outcome.diagnostic.kind);
    try std.testing.expect(core.token_limit >= 4);

    // The numbers read here are the numbers the f64 modes read, so a quantity is never
    // interpreted two ways.
    try std.testing.expectEqualStrings("1000 m", evaluate("1e3", .length, index(.length, "m").?, index(.length, "m").?).outcome.value.text());
    try std.testing.expectEqualStrings("0.1 m", evaluate("1e-1", .length, index(.length, "m").?, index(.length, "m").?).outcome.value.text());
}

test "a swap carries the number with its unit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator(); // dupeSentinel allocates the sentinel too, so no frees here
    const km = index(.length, "km").?;
    const mi = index(.length, "mi").?;

    // The entry becomes the number the result produced, and the result shows the
    // number the entry had, so the number and its unit are traded. The entry keeps no
    // notation, since the swapped selectors name the units, so the rewrite is the
    // number alone. 10 km is 6.21371192237334 mi.
    const rewritten = rewriteSwap("10 km to mi", .length, km, mi, alloc) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("6.21371192237334", rewritten);
    // Read back through the swapped pair, the entry produces the number the original
    // entry had, because the display round-trips.
    try std.testing.expectApproxEqRel(numeric(evaluate(rewritten, .length, mi, km).outcome.value.text()).?, 10.0, 1e-9);

    // A swap twice is the identity, which is what a swap button has to be.
    const again = rewriteSwap(rewritten, .length, mi, km, alloc) orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqRel(std.fmt.parseFloat(f64, again) catch 0.0, 10.0, 1e-9);

    // A source-only entry swaps the same way; the typed unit is what the number
    // travelled with, so it is the pair the rewrite is read through.
    try std.testing.expectEqualStrings("6.21371192237334", rewriteSwap("10 km", .length, km, mi, alloc) orelse return error.TestUnexpectedResult);

    // Nothing to swap when there is no result, so a swap never invents a reading. The
    // selectors still move in the UI; only the entry text is left alone.
    try std.testing.expect(rewriteSwap("", .length, km, mi, alloc) == null);
    try std.testing.expect(rewriteSwap("km", .length, km, mi, alloc) == null);
    try std.testing.expect(rewriteSwap("10 km to xyz", .length, km, mi, alloc) == null);
    try std.testing.expect(rewriteSwap("10", .length, unitsOf(.length).len, mi, alloc) == null);

    // Affine units carry the number the same way. 37 C is 98.6 F, and 98.6 F read
    // back is 37 C. The formatter prints 98.6 as 98.5999999999999, so this is checked
    // as a value rather than as text.
    const c = index(.temperature, "c").?;
    const f = index(.temperature, "f").?;
    const temp = rewriteSwap("37 c to f", .temperature, c, f, alloc) orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqRel(std.fmt.parseFloat(f64, temp) catch 0.0, 98.6, 1e-9);
    try std.testing.expectApproxEqRel(numeric(evaluate(temp, .temperature, f, c).outcome.value.text()).?, 37.0, 1e-9);
    // The two directions are not inverses for a quantity typed by hand: 37 F is
    // 2.7777777777777777 C, not 37 C. Only the round-trip through the display is.
    try std.testing.expectApproxEqRel(numeric(evaluate("37 f", .temperature, f, c).outcome.value.text()).?, 2.7777777777777777, 1e-9);

    // A negative quantity keeps its sign through a swap. -40 F is -40 C, and -40 C
    // reads back as -40 F, because -40 is the point where the two scales agree. The
    // formatter rounds that boundary by one decimal ULP, so it is checked as a value.
    const neg = rewriteSwap("-40 f to c", .temperature, f, c, alloc) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("-40", neg);
    const neg_back = rewriteSwap(neg, .temperature, c, f, alloc) orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(std.fmt.parseFloat(f64, neg_back) catch 0.0, -40.0, 1e-12);

    // A swap is always read in the units of the category in use. A mass entry keeps
    // mass units: 10 kg is 22.0462262184878 lb, and the round-trip returns 10 kg.
    const kg = index(.mass, "kg").?;
    const lb = index(.mass, "lb").?;
    const mass_entry = rewriteSwap("10 kg to lb", .mass, kg, lb, alloc) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("22.0462262184878", mass_entry);
    try std.testing.expectApproxEqRel(numeric(evaluate(mass_entry, .mass, lb, kg).outcome.value.text()).?, 10.0, 1e-9);

    // A category whose table is shorter than the position it was handed is refused,
    // so a stale selector from another category cannot swap.
    const pair = defaults(.angle);
    try std.testing.expect(rewriteSwap("180 deg", .angle, pair.from, pair.to, alloc) != null);
    try std.testing.expect(rewriteSwap("180 deg", .angle, 99, pair.to, alloc) == null);
}

test "no unit symbol is something the grammar would refuse" {
    // Every symbol is one token of the accepted characters, so a displayed unit can
    // always be typed back and read as the same unit.
    var total: usize = 0;
    for (categories) |category| {
        try std.testing.expect(unitsOf(category).len >= 2);
        for (unitsOf(category)) |unit| {
            const label = std.mem.span(unit.symbol);
            try std.testing.expect(label.len > 0);
            for (label) |c| {
                try std.testing.expect(std.ascii.isAlphanumeric(c));
                try std.testing.expect(c < 128);
            }
            try std.testing.expect(index(category, label) != null);
            try std.testing.expect(unit.scale != 0);
            total += 1;
        }
        // `to` is the keyword, never a unit, so a typed pair is never ambiguous.
        try std.testing.expect(index(category, "to") == null);
    }
    try std.testing.expectEqual(@as(usize, 12), categories.len);
    try std.testing.expectEqual(@as(usize, 95), total);
}
