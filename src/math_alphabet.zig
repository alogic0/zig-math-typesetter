//! MathML Core-safe mathematical alphanumeric Unicode mapping.

const std = @import("std");
const MathAlphabet = @import("command_registry.zig").MathAlphabet;

/// Maps a supported Latin, Greek, or digit scalar to its Unicode mathematical
/// alphabet scalar. Scalars without a character in the selected alphabet are
/// preserved.
pub fn mapScalar(alphabet: MathAlphabet, scalar: u21) u21 {
    return switch (alphabet) {
        .roman => scalar,
        .bold => mapGreek(scalar, 0x1D6A8, 0x1D6C2) orelse
            mapContiguous(scalar, 0x1D400, 0x1D41A, 0x1D7CE),
        .italic => mapGreek(scalar, 0x1D6E2, 0x1D6FC) orelse mapItalic(scalar),
        .sans_serif => mapContiguous(scalar, 0x1D5A0, 0x1D5BA, 0x1D7E2),
        .monospace => mapContiguous(scalar, 0x1D670, 0x1D68A, 0x1D7F6),
        .double_struck => mapDoubleStruck(scalar),
        .script => mapScript(scalar),
        .fraktur => mapFraktur(scalar),
    };
}

fn mapGreek(scalar: u21, uppercase: u21, lowercase: u21) ?u21 {
    if (scalar >= 'Α' and scalar <= 'Ρ') return uppercase + scalar - 'Α';
    if (scalar == 'ϴ') return uppercase + 17;
    if (scalar >= 'Σ' and scalar <= 'Ω') return uppercase + 18 + scalar - 'Σ';
    if (scalar == '∇') return uppercase + 25;

    if (scalar >= 'α' and scalar <= 'ρ') return lowercase + scalar - 'α';
    if (scalar == 'ς') return lowercase + 17;
    if (scalar >= 'σ' and scalar <= 'ω') return lowercase + 18 + scalar - 'σ';
    if (scalar == '∂') return lowercase + 25;
    return switch (scalar) {
        'ϵ' => lowercase + 26,
        'ϑ' => lowercase + 27,
        'ϰ' => lowercase + 28,
        'ϕ' => lowercase + 29,
        'ϱ' => lowercase + 30,
        'ϖ' => lowercase + 31,
        else => null,
    };
}

fn mapContiguous(scalar: u21, upper: u21, lower: u21, digit: u21) u21 {
    if (scalar >= 'A' and scalar <= 'Z') return upper + scalar - 'A';
    if (scalar >= 'a' and scalar <= 'z') return lower + scalar - 'a';
    if (scalar >= '0' and scalar <= '9') return digit + scalar - '0';
    return scalar;
}

fn mapItalic(scalar: u21) u21 {
    if (scalar >= 'A' and scalar <= 'Z') return 0x1D434 + scalar - 'A';
    if (scalar >= 'a' and scalar <= 'g') return 0x1D44E + scalar - 'a';
    if (scalar == 'h') return 0x210E;
    if (scalar >= 'i' and scalar <= 'z') return 0x1D456 + scalar - 'i';
    return scalar;
}

fn mapDoubleStruck(scalar: u21) u21 {
    if (scalar >= 'a' and scalar <= 'z') return 0x1D552 + scalar - 'a';
    if (scalar >= '0' and scalar <= '9') return 0x1D7D8 + scalar - '0';
    if (scalar < 'A' or scalar > 'Z') return scalar;
    return switch (scalar) {
        'C' => 0x2102,
        'H' => 0x210D,
        'N' => 0x2115,
        'P' => 0x2119,
        'Q' => 0x211A,
        'R' => 0x211D,
        'Z' => 0x2124,
        else => 0x1D538 + scalar - 'A',
    };
}

fn mapScript(scalar: u21) u21 {
    if (scalar >= 'A' and scalar <= 'Z') return scriptUpper(scalar);
    if (scalar >= 'a' and scalar <= 'z') return scriptLower(scalar);
    return scalar;
}

fn mapFraktur(scalar: u21) u21 {
    if (scalar >= 'a' and scalar <= 'z') return 0x1D51E + scalar - 'a';
    if (scalar < 'A' or scalar > 'Z') return scalar;
    return switch (scalar) {
        'C' => 0x212D,
        'H' => 0x210C,
        'I' => 0x2111,
        'R' => 0x211C,
        'Z' => 0x2128,
        else => 0x1D504 + scalar - 'A',
    };
}

fn scriptUpper(scalar: u21) u21 {
    return switch (scalar) {
        'A' => 0x1D49C,
        'B' => 0x212C,
        'C' => 0x1D49E,
        'D' => 0x1D49F,
        'E' => 0x2130,
        'F' => 0x2131,
        'G' => 0x1D4A2,
        'H' => 0x210B,
        'I' => 0x2110,
        'J' => 0x1D4A5,
        'K' => 0x1D4A6,
        'L' => 0x2112,
        'M' => 0x2133,
        'N' => 0x1D4A9,
        'O' => 0x1D4AA,
        'P' => 0x1D4AB,
        'Q' => 0x1D4AC,
        'R' => 0x211B,
        'S' => 0x1D4AE,
        'T' => 0x1D4AF,
        'U' => 0x1D4B0,
        'V' => 0x1D4B1,
        'W' => 0x1D4B2,
        'X' => 0x1D4B3,
        'Y' => 0x1D4B4,
        'Z' => 0x1D4B5,
        else => unreachable,
    };
}

fn scriptLower(scalar: u21) u21 {
    return switch (scalar) {
        'a' => 0x1D4B6,
        'b' => 0x1D4B7,
        'c' => 0x1D4B8,
        'd' => 0x1D4B9,
        'e' => 0x212F,
        'f' => 0x1D4BB,
        'g' => 0x210A,
        'h' => 0x1D4BD,
        'i' => 0x1D4BE,
        'j' => 0x1D4BF,
        'k' => 0x1D4C0,
        'l' => 0x1D4C1,
        'm' => 0x1D4C2,
        'n' => 0x1D4C3,
        'o' => 0x2134,
        'p' => 0x1D4C5,
        'q' => 0x1D4C6,
        'r' => 0x1D4C7,
        's' => 0x1D4C8,
        't' => 0x1D4C9,
        'u' => 0x1D4CA,
        'v' => 0x1D4CB,
        'w' => 0x1D4CC,
        'x' => 0x1D4CD,
        'y' => 0x1D4CE,
        'z' => 0x1D4CF,
        else => unreachable,
    };
}

test "maps every supported mathematical alphabet" {
    try std.testing.expectEqual(@as(u21, 'A'), mapScalar(.roman, 'A'));
    try std.testing.expectEqual(@as(u21, 0x1D400), mapScalar(.bold, 'A'));
    try std.testing.expectEqual(@as(u21, 0x210E), mapScalar(.italic, 'h'));
    try std.testing.expectEqual(@as(u21, 0x1D5C3), mapScalar(.sans_serif, 'j'));
    try std.testing.expectEqual(@as(u21, 0x1D7FF), mapScalar(.monospace, '9'));
    try std.testing.expectEqual(@as(u21, 0x211D), mapScalar(.double_struck, 'R'));
    try std.testing.expectEqual(@as(u21, 0x1D53B), mapScalar(.double_struck, 'D'));
    try std.testing.expectEqual(@as(u21, 0x1D550), mapScalar(.double_struck, 'Y'));
    try std.testing.expectEqual(@as(u21, 0x1D552), mapScalar(.double_struck, 'a'));
    try std.testing.expectEqual(@as(u21, 0x2133), mapScalar(.script, 'M'));
    try std.testing.expectEqual(@as(u21, 0x2134), mapScalar(.script, 'o'));
    try std.testing.expectEqual(@as(u21, 0x1D504), mapScalar(.fraktur, 'A'));
    try std.testing.expectEqual(@as(u21, 0x212D), mapScalar(.fraktur, 'C'));
    try std.testing.expectEqual(@as(u21, 0x210C), mapScalar(.fraktur, 'H'));
    try std.testing.expectEqual(@as(u21, 0x2111), mapScalar(.fraktur, 'I'));
    try std.testing.expectEqual(@as(u21, 0x211C), mapScalar(.fraktur, 'R'));
    try std.testing.expectEqual(@as(u21, 0x2128), mapScalar(.fraktur, 'Z'));
    try std.testing.expectEqual(@as(u21, 0x1D51E), mapScalar(.fraktur, 'a'));
    try std.testing.expectEqual(@as(u21, 0x1D537), mapScalar(.fraktur, 'z'));
    try std.testing.expectEqual(@as(u21, 0x1D6AA), mapScalar(.bold, 'Γ'));
    try std.testing.expectEqual(@as(u21, 0x1D6BA), mapScalar(.bold, 'Σ'));
    try std.testing.expectEqual(@as(u21, 0x1D6D3), mapScalar(.bold, 'ς'));
    try std.testing.expectEqual(@as(u21, 0x1D6E1), mapScalar(.bold, 'ϖ'));
    try std.testing.expectEqual(@as(u21, 0x1D6FB), mapScalar(.italic, '∇'));
    try std.testing.expectEqual(@as(u21, 0x1D717), mapScalar(.italic, 'ϑ'));
    try std.testing.expectEqual(@as(u21, 'α'), mapScalar(.double_struck, 'α'));
    try std.testing.expectEqual(@as(u21, '+'), mapScalar(.bold, '+'));
    try std.testing.expectEqual(@as(u21, '7'), mapScalar(.script, '7'));
    try std.testing.expectEqual(@as(u21, '7'), mapScalar(.fraktur, '7'));
}
