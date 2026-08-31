//! Parser from source-spanned tokens to the semantic expression tree.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const ast = @import("ast.zig");
const command_registry = @import("command_registry.zig");
const diagnostic = @import("diagnostic.zig");
const document = @import("document.zig");
const limits_module = @import("limits.zig");
const options_module = @import("options.zig");
const token = @import("token.zig");

const Counter = limits_module.Counter;
const Diagnostic = diagnostic.Diagnostic;
const DiagnosticCode = diagnostic.Code;
const LexicalDocument = document.Document;
const Limits = limits_module.Limits;
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const Profile = options_module.Profile;
const Span = diagnostic.Span;
const Symbol = command_registry.Symbol;
const Token = token.Token;
const TokenKind = token.Kind;

pub const ParsedDocument = struct {
    lexical: LexicalDocument,
    syntax_tree: ast.Tree,

    pub fn deinit(parsed: *ParsedDocument) void {
        parsed.syntax_tree.deinit();
        parsed.lexical.deinit();
        parsed.* = undefined;
    }

    pub fn source(parsed: ParsedDocument) []const u8 {
        return parsed.lexical.source();
    }

    pub fn tree(parsed: *const ParsedDocument) *const ast.Tree {
        return &parsed.syntax_tree;
    }
};

pub const Result = union(enum) {
    document: ParsedDocument,
    diagnostic: Diagnostic,

    /// Releases a successful parsed document. Diagnostic results own no memory.
    pub fn deinit(result: *Result) void {
        switch (result.*) {
            .document => |*parsed| parsed.deinit(),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

const TreeResult = union(enum) {
    tree: ast.Tree,
    diagnostic: Diagnostic,
};

const ParseFailure = error{ParseFailure};
const ParseError = Allocator.Error || ParseFailure;

const RowTerminator = union(enum) {
    token: struct {
        closing_kind: TokenKind,
        opening_span: Span,
    },
    right_fence: Span,
    table_cell: Span,
    substack: Span,
};

const FenceSide = enum { left, right };

const ParsedFenceDelimiter = struct {
    value: ast.FenceDelimiter,
    span: Span,
};

const ParsedEnvironmentName = struct {
    value: []const u8,
    span: Span,
    closing_span: Span,
};

const Parser = struct {
    allocator: Allocator,
    source: []const u8,
    tokens: []const Token,
    limits: Limits,
    profile: Profile,
    cursor: usize = 0,
    nodes: ArrayList(Node) = .empty,
    child_indices: ArrayList(NodeIndex) = .empty,
    node_count: Counter,
    failure: ?Diagnostic = null,

    fn init(
        allocator: Allocator,
        source: []const u8,
        tokens: []const Token,
        limits: Limits,
        profile: Profile,
    ) Parser {
        return .{
            .allocator = allocator,
            .source = source,
            .tokens = tokens,
            .limits = limits,
            .profile = profile,
            .node_count = Counter.init(limits.max_nodes),
        };
    }

    fn deinit(parser: *Parser) void {
        parser.child_indices.deinit(parser.allocator);
        parser.nodes.deinit(parser.allocator);
    }

    fn buildTree(parser: *Parser) ParseError!ast.Tree {
        const root = try parser.parseRow(0, 0, null);
        const nodes = try parser.nodes.toOwnedSlice(parser.allocator);
        errdefer parser.allocator.free(nodes);
        const children = try parser.child_indices.toOwnedSlice(parser.allocator);
        return ast.Tree.initOwned(parser.allocator, nodes, children, root);
    }

    fn parseRow(
        parser: *Parser,
        depth: u16,
        start: u32,
        terminator: ?RowTerminator,
    ) ParseError!NodeIndex {
        var children: ArrayList(NodeIndex) = .empty;
        defer children.deinit(parser.allocator);

        while (true) {
            const current_token = parser.current();
            if (parser.isCommand(current_token, "end")) {
                if (terminator) |value| switch (value) {
                    .table_cell => return parser.finishRow(&children, .{
                        .start = start,
                        .end = current_token.span.start,
                    }),
                    .token, .right_fence, .substack => {},
                };
                return parser.fail(
                    if (parser.profile.includes(.ams)) .mismatched_environment else .unknown_command,
                    current_token.span,
                );
            }
            if (parser.isRightFenceCommand(current_token)) {
                if (terminator) |value| switch (value) {
                    .right_fence => {
                        return parser.finishRow(&children, .{
                            .start = start,
                            .end = current_token.span.start,
                        });
                    },
                    .token, .substack => {},
                    .table_cell => {},
                };
                return parser.fail(.unmatched_right, current_token.span);
            }
            switch (current_token.kind) {
                .end_of_input => {
                    if (terminator) |value| return switch (value) {
                        .token => |token_terminator| parser.fail(
                            .unclosed_group,
                            token_terminator.opening_span,
                        ),
                        .right_fence => |opening_span| parser.fail(
                            .unclosed_fence,
                            opening_span,
                        ),
                        .table_cell => |opening_span| parser.fail(
                            .unclosed_environment,
                            opening_span,
                        ),
                        .substack => |opening_span| parser.fail(.unclosed_group, opening_span),
                    };
                    return parser.finishRow(&children, .{ .start = start, .end = current_token.span.start });
                },
                .close_group, .close_optional => {
                    const expected = terminator orelse {
                        return parser.fail(.unexpected_token, current_token.span);
                    };
                    const token_terminator = switch (expected) {
                        .token => |value| value,
                        .right_fence => return parser.fail(.unexpected_token, current_token.span),
                        .table_cell => return parser.fail(.unexpected_token, current_token.span),
                        .substack => return parser.finishRow(&children, .{
                            .start = start,
                            .end = current_token.span.start,
                        }),
                    };
                    if (current_token.kind != token_terminator.closing_kind) {
                        return parser.fail(.unexpected_token, current_token.span);
                    }
                    return parser.finishRow(&children, .{ .start = start, .end = current_token.span.start });
                },
                .alignment, .row_separator => {
                    if (terminator) |value| switch (value) {
                        .table_cell => return parser.finishRow(&children, .{
                            .start = start,
                            .end = current_token.span.start,
                        }),
                        .token, .right_fence => {},
                        .substack => return parser.finishRow(&children, .{
                            .start = start,
                            .end = current_token.span.start,
                        }),
                    };
                    return parser.fail(.unexpected_token, current_token.span);
                },
                .whitespace, .comment => parser.cursor += 1,
                else => try children.append(parser.allocator, try parser.parseAtom(depth)),
            }
        }
    }

    fn parseAtom(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const base = try parser.parsePrimary(depth);
        const base_item = parser.nodes.items[@intCast(base)];
        if (base_item.data == .spacing or base_item.data == .relax) return base;
        const modified_base = try parser.parseLimitModifier(base);
        return parser.parseScripts(modified_base, depth);
    }

    fn parsePrimary(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const current_token = parser.current();
        return switch (current_token.kind) {
            .identifier, .unicode_scalar => parser.consumeLeaf(.identifier),
            .number => parser.consumeLeaf(.number),
            .operator => parser.consumeLeaf(.operator),
            .punctuation => parser.consumeLeaf(.punctuation),
            .open_group => parser.parseGroup(depth),
            .control_word, .control_symbol => parser.parseCommand(depth),
            else => parser.fail(.unexpected_token, current_token.span),
        };
    }

    fn parseEnvironment(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, command_token.span);
        }
        parser.cursor += 1;
        const opening_name = try parser.parseEnvironmentName();
        const table_kind = tableKindForEnvironment(opening_name.value) orelse
            return parser.fail(.unknown_environment, opening_name.span);
        const columns = if (table_kind == .array)
            try parser.parseArrayColumns(depth)
        else
            null;
        const expected_columns: ?usize = if (table_kind == .aligned_at)
            @as(usize, try parser.parseAlignedAtPairCount()) * 2
        else if (table_kind == .split)
            2
        else if (columns) |range|
            @intCast(range.len)
        else
            null;

        var rows: ArrayList(NodeIndex) = .empty;
        defer rows.deinit(parser.allocator);
        var row_count = Counter.init(parser.limits.max_matrix_rows);

        while (true) {
            parser.skipIgnored();
            if (parser.isCommand(parser.current(), "end")) break;

            var cells: ArrayList(NodeIndex) = .empty;
            defer cells.deinit(parser.allocator);
            var column_count = Counter.init(parser.limits.max_matrix_columns);
            const row_start = parser.current().span.start;

            while (true) {
                const cell_start = parser.current().span.start;
                const cell = try parser.parseRow(depth + 1, cell_start, .{
                    .table_cell = command_token.span,
                });
                column_count.consume(1) catch {
                    return parser.fail(.too_many_matrix_columns, parser.nodeSpan(cell));
                };
                try cells.append(parser.allocator, cell);

                const delimiter = parser.current();
                if (delimiter.kind == .alignment) {
                    if (table_kind == .gathered or table_kind == .multline) {
                        return parser.fail(.unexpected_token, delimiter.span);
                    }
                    parser.cursor += 1;
                    continue;
                }

                if (expected_columns) |expected| {
                    if (cells.items.len != expected) {
                        return parser.fail(.unexpected_token, delimiter.span);
                    }
                }

                const row = try parser.finishTableRow(&cells, .{
                    .start = row_start,
                    .end = parser.nodeSpan(cell).end,
                });
                row_count.consume(1) catch {
                    return parser.fail(.too_many_matrix_rows, parser.nodeSpan(row));
                };
                try rows.append(parser.allocator, row);

                if (delimiter.kind == .row_separator) {
                    parser.cursor += 1;
                    break;
                }
                std.debug.assert(parser.isCommand(delimiter, "end"));
                break;
            }
        }

        const ending_command = parser.current();
        std.debug.assert(parser.isCommand(ending_command, "end"));
        parser.cursor += 1;
        const closing_name = try parser.parseEnvironmentName();
        if (!std.mem.eql(u8, opening_name.value, closing_name.value)) {
            return parser.fail(.mismatched_environment, closing_name.span);
        }

        const rows_start: u32 = @intCast(parser.child_indices.items.len);
        const rows_len: u32 = @intCast(rows.items.len);
        try parser.child_indices.appendSlice(parser.allocator, rows.items);
        const table = try parser.addNode(.{
            .span = .{
                .start = command_token.span.start,
                .end = closing_name.closing_span.end,
            },
            .data = .{ .table = .{
                .rows = .{ .start = rows_start, .len = rows_len },
                .kind = table_kind,
            } },
        });
        if (columns) |array_columns| {
            return parser.addNode(.{
                .span = parser.nodeSpan(table),
                .data = .{ .array = .{ .table = table, .columns = array_columns } },
            });
        }
        return table;
    }

    fn parseEnvironmentName(parser: *Parser) ParseError!ParsedEnvironmentName {
        parser.skipIgnored();
        const opening = parser.current();
        if (opening.kind != .open_group) {
            return parser.fail(.missing_argument, opening.span);
        }
        parser.cursor += 1;
        const start = opening.span.end;
        var has_name = false;
        while (parser.current().kind != .close_group) {
            const current_token = parser.current();
            if (current_token.kind == .end_of_input) {
                return parser.fail(.unclosed_group, opening.span);
            }
            if (current_token.kind != .identifier) {
                return parser.fail(.unknown_environment, current_token.span);
            }
            has_name = true;
            parser.cursor += 1;
        }
        const closing = parser.current();
        const name_span: Span = .{ .start = start, .end = closing.span.start };
        if (!has_name) return parser.fail(.unknown_environment, name_span);
        parser.cursor += 1;
        return .{
            .value = parser.source[@intCast(name_span.start)..@intCast(name_span.end)],
            .span = name_span,
            .closing_span = closing.span,
        };
    }

    fn parseAlignedAtPairCount(parser: *Parser) ParseError!u16 {
        parser.skipIgnored();
        const opening = parser.current();
        if (opening.kind != .open_group) return parser.fail(.missing_argument, opening.span);
        parser.cursor += 1;
        parser.skipIgnored();

        const count_token = parser.current();
        if (count_token.kind != .number) return parser.fail(.unexpected_token, count_token.span);
        const count = std.fmt.parseInt(
            u16,
            count_token.lexeme(parser.source).?,
            10,
        ) catch return parser.fail(.too_many_matrix_columns, count_token.span);
        if (count == 0) return parser.fail(.unexpected_token, count_token.span);
        if (@as(usize, count) * 2 > parser.limits.max_matrix_columns) {
            return parser.fail(.too_many_matrix_columns, count_token.span);
        }
        parser.cursor += 1;
        parser.skipIgnored();

        const closing = parser.current();
        if (closing.kind == .end_of_input) return parser.fail(.unclosed_group, opening.span);
        if (closing.kind != .close_group) return parser.fail(.unexpected_token, closing.span);
        parser.cursor += 1;
        return count;
    }

    fn parseArrayColumns(parser: *Parser, depth: u16) ParseError!ast.ChildRange {
        parser.skipIgnored();
        const opening = parser.current();
        if (opening.kind != .open_group) return parser.fail(.missing_argument, opening.span);
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, opening.span);
        }
        parser.cursor += 1;

        var columns: ArrayList(NodeIndex) = .empty;
        defer columns.deinit(parser.allocator);
        var column_count = Counter.init(parser.limits.max_matrix_columns);
        var pending_separator: ?Span = null;
        while (true) {
            parser.skipIgnored();
            const current_token = parser.current();
            if (current_token.kind == .end_of_input) {
                return parser.fail(.unclosed_group, opening.span);
            }
            if (current_token.kind == .close_group) {
                if (columns.items.len == 0) {
                    return parser.fail(.missing_argument, current_token.span);
                }
                if (pending_separator) |span| return parser.fail(.unexpected_token, span);
                parser.cursor += 1;
                break;
            }
            if (current_token.kind == .operator and
                std.mem.eql(u8, current_token.lexeme(parser.source).?, "|"))
            {
                if (columns.items.len == 0 or pending_separator != null) {
                    return parser.fail(.unexpected_token, current_token.span);
                }
                const column_index: usize = @intCast(columns.items[columns.items.len - 1]);
                const column = &parser.nodes.items[column_index];
                column.data.column_alignment = switch (column.data.column_alignment) {
                    .left => .left_with_separator,
                    .center => .center_with_separator,
                    .right => .right_with_separator,
                    else => unreachable,
                };
                column.span.end = current_token.span.end;
                pending_separator = current_token.span;
                parser.cursor += 1;
                continue;
            }
            if (current_token.kind != .identifier) {
                return parser.fail(.unexpected_token, current_token.span);
            }
            const alignment: ast.ColumnAlignment = switch (current_token.lexeme(parser.source).?[0]) {
                'l' => .left,
                'c' => .center,
                'r' => .right,
                else => return parser.fail(.unexpected_token, current_token.span),
            };
            column_count.consume(1) catch {
                return parser.fail(.too_many_matrix_columns, current_token.span);
            };
            try columns.append(parser.allocator, try parser.addNode(.{
                .span = current_token.span,
                .data = .{ .column_alignment = alignment },
            }));
            pending_separator = null;
            parser.cursor += 1;
        }

        const start: u32 = @intCast(parser.child_indices.items.len);
        const len: u32 = @intCast(columns.items.len);
        try parser.child_indices.appendSlice(parser.allocator, columns.items);
        return .{ .start = start, .len = len };
    }

    fn parseCommand(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const command_token = parser.current();
        const lexeme = command_token.lexeme(parser.source) orelse unreachable;
        std.debug.assert(lexeme.len >= 1 and lexeme[0] == '\\');
        const entry = command_registry.lookup(lexeme[1..]) orelse {
            return parser.fail(.unknown_command, command_token.span);
        };
        if (!parser.profile.includes(entry.required_profile)) {
            return parser.fail(.unknown_command, command_token.span);
        }

        return switch (entry.action) {
            .symbol => |symbol| symbol_node: {
                parser.cursor += 1;
                break :symbol_node parser.addNode(.{
                    .span = command_token.span,
                    .data = .{ .symbol = symbol },
                });
            },
            .named_operator => |operator| operator_node: {
                parser.cursor += 1;
                break :operator_node parser.addNode(.{
                    .span = command_token.span,
                    .data = .{ .named_operator = operator },
                });
            },
            .accent => |accent| parser.parseAccent(command_token, depth, accent),
            .math_alphabet => |alphabet| parser.parseMathAlphabet(command_token, depth, alphabet),
            .math_style => |style| parser.parseMathStyle(command_token, depth, style),
            .math_size => |size| parser.parseMathSize(command_token, depth, size),
            .math_color => parser.parseMathColor(command_token, depth),
            .limit_modifier => parser.fail(.unexpected_token, command_token.span),
            .fraction => |kind| parser.parseFraction(command_token, depth, kind),
            .square_root => parser.parseRoot(command_token, depth),
            .text => parser.parseText(command_token, depth),
            .operator_name => parser.parseOperatorName(command_token, depth),
            .math_operator => parser.parseMathOperator(command_token, depth),
            .parenthesized_modulo => parser.parseUnaryStructure(
                command_token,
                depth,
                .parenthesized_modulo,
            ),
            .substack => parser.parseSubstack(command_token, depth),
            .overline => parser.parseUnaryStructure(command_token, depth, .overline),
            .underline => parser.parseUnaryStructure(command_token, depth, .underline),
            .overbrace => parser.parseUnaryStructure(command_token, depth, .overbrace),
            .underbrace => parser.parseUnaryStructure(command_token, depth, .underbrace),
            .overset => parser.parseAnnotation(command_token, depth, .overset),
            .underset => parser.parseAnnotation(command_token, depth, .underset),
            .left_fence => parser.parseFence(command_token, depth),
            .right_fence => parser.fail(.unmatched_right, command_token.span),
            .begin_environment => parser.parseEnvironment(command_token, depth),
            .end_environment => parser.fail(.mismatched_environment, command_token.span),
            .relax => relax_node: {
                parser.cursor += 1;
                break :relax_node parser.addNode(.{
                    .span = command_token.span,
                    .data = .relax,
                });
            },
            .spacing => |spacing| spacing_node: {
                parser.cursor += 1;
                break :spacing_node parser.addNode(.{
                    .span = command_token.span,
                    .data = .{ .spacing = spacing },
                });
            },
        };
    }

    fn parseFraction(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        kind: command_registry.FractionKind,
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const numerator = try parser.parseRequiredGroup(depth);
        const denominator = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{
                .start = command_token.span.start,
                .end = parser.nodeSpan(denominator).end,
            },
            .data = .{ .fraction = .{
                .numerator = numerator,
                .denominator = denominator,
                .kind = kind,
            } },
        });
    }

    fn parseSubstack(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        parser.cursor += 1;
        parser.skipIgnored();
        const opening = parser.current();
        if (opening.kind != .open_group) return parser.fail(.missing_argument, opening.span);
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, opening.span);
        }
        parser.cursor += 1;

        var rows: ArrayList(NodeIndex) = .empty;
        defer rows.deinit(parser.allocator);
        var row_count = Counter.init(parser.limits.max_matrix_rows);
        var closing_span = opening.span;
        while (true) {
            const row_start = parser.current().span.start;
            const cell = try parser.parseRow(depth + 1, row_start, .{ .substack = opening.span });
            if (parser.current().kind == .alignment) {
                return parser.fail(.unexpected_token, parser.current().span);
            }
            var cells: ArrayList(NodeIndex) = .empty;
            defer cells.deinit(parser.allocator);
            try cells.append(parser.allocator, cell);
            const row = try parser.finishTableRow(&cells, .{
                .start = row_start,
                .end = parser.nodeSpan(cell).end,
            });
            row_count.consume(1) catch return parser.fail(.too_many_matrix_rows, parser.nodeSpan(row));
            try rows.append(parser.allocator, row);

            if (parser.current().kind == .row_separator) {
                parser.cursor += 1;
                continue;
            }
            std.debug.assert(parser.current().kind == .close_group);
            closing_span = parser.current().span;
            parser.cursor += 1;
            break;
        }

        const rows_start: u32 = @intCast(parser.child_indices.items.len);
        const rows_len: u32 = @intCast(rows.items.len);
        try parser.child_indices.appendSlice(parser.allocator, rows.items);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = closing_span.end },
            .data = .{ .table = .{
                .rows = .{ .start = rows_start, .len = rows_len },
                .kind = .substack,
            } },
        });
    }

    fn parseMathAlphabet(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        alphabet: command_registry.MathAlphabet,
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const body = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = .{ .math_alphabet = .{ .body = body, .kind = alphabet } },
        });
    }

    fn parseMathStyle(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        style: command_registry.MathStyle,
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const body = try parser.parseRequiredAtom(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = .{ .math_style = .{ .body = body, .kind = style } },
        });
    }

    fn parseMathSize(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        size: command_registry.MathSize,
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const body = try parser.parseRequiredAtom(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = .{ .math_size = .{ .body = body, .kind = size } },
        });
    }

    fn parseMathColor(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        parser.cursor += 1;
        const color = try parser.parseColorName();
        const body = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = .{ .math_color = .{ .body = body, .kind = color } },
        });
    }

    fn parseColorName(parser: *Parser) ParseError!command_registry.MathColor {
        parser.skipIgnored();
        const opening = parser.current();
        if (opening.kind != .open_group) return parser.fail(.missing_argument, opening.span);
        parser.cursor += 1;
        const start = opening.span.end;
        var has_name = false;
        while (parser.current().kind != .close_group) {
            const current_token = parser.current();
            if (current_token.kind == .end_of_input) {
                return parser.fail(.unclosed_group, opening.span);
            }
            if (current_token.kind != .identifier) {
                return parser.fail(.unexpected_token, current_token.span);
            }
            has_name = true;
            parser.cursor += 1;
        }
        const closing = parser.current();
        const name_span: Span = .{ .start = start, .end = closing.span.start };
        if (!has_name) return parser.fail(.missing_argument, name_span);
        const name = parser.source[@intCast(name_span.start)..@intCast(name_span.end)];
        const color = command_registry.lookupMathColor(name) orelse
            return parser.fail(.unexpected_token, name_span);
        parser.cursor += 1;
        return color;
    }

    fn parseRequiredGroup(parser: *Parser, depth: u16) ParseError!NodeIndex {
        parser.skipIgnored();
        const argument = parser.current();
        if (argument.kind != .open_group) {
            return parser.fail(.missing_argument, argument.span);
        }
        return parser.parseGroup(depth);
    }

    fn parseRoot(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        parser.cursor += 1;
        parser.skipIgnored();
        const index = if (parser.current().kind == .open_optional)
            try parser.parseOptionalArgument(depth)
        else
            null;
        const radicand = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{
                .start = command_token.span.start,
                .end = parser.nodeSpan(radicand).end,
            },
            .data = .{ .root = .{
                .radicand = radicand,
                .index = index,
            } },
        });
    }

    fn parseOptionalArgument(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const opening = parser.current();
        std.debug.assert(opening.kind == .open_optional);
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, opening.span);
        }
        parser.cursor += 1;

        const body = try parser.parseRow(depth + 1, opening.span.end, .{ .token = .{
            .closing_kind = .close_optional,
            .opening_span = opening.span,
        } });
        const closing = parser.current();
        std.debug.assert(closing.kind == .close_optional);
        parser.cursor += 1;
        return body;
    }

    fn parseText(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        parser.cursor += 1;
        return parser.parseFlatText(command_token, depth, .text);
    }

    fn parseOperatorName(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        parser.cursor += 1;
        const starred = parser.current().kind == .operator and
            std.mem.eql(u8, parser.current().lexeme(parser.source).?, "*");
        if (starred) parser.cursor += 1;

        const name = try parser.parseFlatText(command_token, depth, .operator_name);
        if (!starred) return name;
        return parser.addNode(.{
            .span = parser.nodeSpan(name),
            .data = .{ .math_operator = .{
                .body = name,
                .limit_behavior = .display_limits,
            } },
        });
    }

    fn parseMathOperator(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        parser.cursor += 1;
        const body = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = .{ .math_operator = .{
                .body = body,
                .limit_behavior = .display_limits,
            } },
        });
    }

    fn parseFlatText(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        comptime tag: std.meta.Tag(ast.Data),
    ) ParseError!NodeIndex {
        parser.skipIgnored();
        const opening = parser.current();
        if (opening.kind != .open_group) {
            return parser.fail(.missing_argument, opening.span);
        }
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, opening.span);
        }
        parser.cursor += 1;

        while (true) {
            const current_token = parser.current();
            switch (current_token.kind) {
                .end_of_input => return parser.fail(.unclosed_group, opening.span),
                .close_group => {
                    parser.cursor += 1;
                    return parser.addNode(.{
                        .span = .{
                            .start = command_token.span.start,
                            .end = current_token.span.end,
                        },
                        .data = @unionInit(ast.Data, @tagName(tag), Span{
                            .start = opening.span.end,
                            .end = current_token.span.start,
                        }),
                    });
                },
                .open_group => return parser.fail(.unexpected_token, current_token.span),
                .control_word, .control_symbol, .row_separator => {
                    return parser.fail(.unsupported_command, current_token.span);
                },
                else => parser.cursor += 1,
            }
        }
    }

    fn parseUnaryStructure(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        comptime tag: std.meta.Tag(ast.Data),
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const body = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = @unionInit(ast.Data, @tagName(tag), body),
        });
    }

    fn parseRequiredAtom(parser: *Parser, depth: u16) ParseError!NodeIndex {
        parser.skipIgnored();
        const argument = parser.current();
        if (argument.kind == .end_of_input) {
            return parser.fail(.missing_argument, argument.span);
        }
        return parser.parsePrimary(depth);
    }

    fn parseAccent(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        accent: command_registry.Accent,
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const body = try parser.parseRequiredAtom(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(body).end },
            .data = .{ .accent = .{ .body = body, .kind = accent } },
        });
    }

    fn parseAnnotation(
        parser: *Parser,
        command_token: Token,
        depth: u16,
        comptime tag: std.meta.Tag(ast.Data),
    ) ParseError!NodeIndex {
        parser.cursor += 1;
        const annotation = try parser.parseRequiredGroup(depth);
        const base = try parser.parseRequiredGroup(depth);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = parser.nodeSpan(base).end },
            .data = @unionInit(ast.Data, @tagName(tag), ast.Annotation{
                .base = base,
                .annotation = annotation,
            }),
        });
    }

    fn parseFence(parser: *Parser, command_token: Token, depth: u16) ParseError!NodeIndex {
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, command_token.span);
        }
        parser.cursor += 1;
        const left = try parser.parseFenceDelimiter(.left);
        const body = try parser.parseRow(depth + 1, left.span.end, .{
            .right_fence = command_token.span,
        });

        const right_command = parser.current();
        std.debug.assert(parser.isRightFenceCommand(right_command));
        parser.cursor += 1;
        const right = try parser.parseFenceDelimiter(.right);
        return parser.addNode(.{
            .span = .{ .start = command_token.span.start, .end = right.span.end },
            .data = .{ .fence = .{
                .left = left.value,
                .body = body,
                .right = right.value,
            } },
        });
    }

    fn parseFenceDelimiter(parser: *Parser, side: FenceSide) ParseError!ParsedFenceDelimiter {
        parser.skipIgnored();
        const delimiter = parser.current();
        const lexeme = delimiter.lexeme(parser.source) orelse unreachable;
        const value: ast.FenceDelimiter = switch (delimiter.kind) {
            .punctuation => if (std.mem.eql(u8, lexeme, "("))
                .left_parenthesis
            else if (std.mem.eql(u8, lexeme, ")"))
                .right_parenthesis
            else if (std.mem.eql(u8, lexeme, "."))
                .invisible
            else
                return parser.fail(.invalid_fence_delimiter, delimiter.span),
            .open_optional => .left_bracket,
            .close_optional => .right_bracket,
            .control_symbol => if (std.mem.eql(u8, lexeme, "\\{"))
                .left_brace
            else if (std.mem.eql(u8, lexeme, "\\}"))
                .right_brace
            else
                return parser.fail(.invalid_fence_delimiter, delimiter.span),
            .control_word => if (std.mem.eql(u8, lexeme, "\\langle"))
                .left_angle
            else if (std.mem.eql(u8, lexeme, "\\rangle"))
                .right_angle
            else if (std.mem.eql(u8, lexeme, "\\lfloor"))
                .left_floor
            else if (std.mem.eql(u8, lexeme, "\\rfloor"))
                .right_floor
            else if (std.mem.eql(u8, lexeme, "\\lceil"))
                .left_ceiling
            else if (std.mem.eql(u8, lexeme, "\\rceil"))
                .right_ceiling
            else if (std.mem.eql(u8, lexeme, "\\Vert"))
                .double_vertical
            else
                return parser.fail(.invalid_fence_delimiter, delimiter.span),
            .operator => if (std.mem.eql(u8, lexeme, "|"))
                .vertical_bar
            else
                return parser.fail(.invalid_fence_delimiter, delimiter.span),
            else => return parser.fail(.invalid_fence_delimiter, delimiter.span),
        };
        const valid = switch (side) {
            .left => switch (value) {
                .left_parenthesis, .left_bracket, .left_brace, .vertical_bar, .left_angle, .left_floor, .left_ceiling, .double_vertical, .invisible => true,
                else => false,
            },
            .right => switch (value) {
                .right_parenthesis, .right_bracket, .right_brace, .vertical_bar, .right_angle, .right_floor, .right_ceiling, .double_vertical, .invisible => true,
                else => false,
            },
        };
        if (!valid) return parser.fail(.invalid_fence_delimiter, delimiter.span);
        parser.cursor += 1;
        return .{ .value = value, .span = delimiter.span };
    }

    fn parseLimitModifier(
        parser: *Parser,
        base: NodeIndex,
    ) ParseError!NodeIndex {
        parser.skipIgnored();
        const candidate = parser.current();
        if (candidate.kind != .control_word) return base;
        const lexeme = candidate.lexeme(parser.source) orelse unreachable;
        const entry = command_registry.lookup(lexeme[1..]) orelse return base;
        const modifier = switch (entry.action) {
            .limit_modifier => |value| value,
            else => return base,
        };
        if (!parser.supportsLimitModifier(base)) {
            return parser.fail(.unexpected_token, candidate.span);
        }
        parser.cursor += 1;
        parser.skipIgnored();
        const next = parser.current();
        if (next.kind == .control_word) {
            const next_lexeme = next.lexeme(parser.source) orelse unreachable;
            if (command_registry.lookup(next_lexeme[1..])) |next_entry| {
                if (next_entry.action == .limit_modifier) {
                    return parser.fail(.unexpected_token, next.span);
                }
            }
        }
        return parser.addNode(.{
            .span = .{ .start = parser.nodeSpan(base).start, .end = candidate.span.end },
            .data = .{ .limit_modified = .{ .base = base, .modifier = modifier } },
        });
    }

    fn supportsLimitModifier(parser: Parser, base: NodeIndex) bool {
        return switch (parser.nodes.items[@intCast(base)].data) {
            .symbol => |symbol| command_registry.lookupSymbol(symbol).atom_class == .large_operator,
            .named_operator, .operator_name, .math_operator => true,
            .math_style => |styled| parser.supportsLimitModifier(styled.body),
            .math_size => |sized| parser.supportsLimitModifier(sized.body),
            .math_color => |colored| parser.supportsLimitModifier(colored.body),
            else => false,
        };
    }

    fn parseScripts(parser: *Parser, base: NodeIndex, depth: u16) ParseError!NodeIndex {
        var subscript: ?NodeIndex = null;
        var superscript: ?NodeIndex = null;
        var end = parser.nodeSpan(base).end;

        while (true) {
            parser.skipIgnored();
            const marker = parser.current();
            switch (marker.kind) {
                .subscript => {
                    if (subscript != null) {
                        return parser.fail(.duplicate_script, marker.span);
                    }
                    parser.cursor += 1;
                    const argument = try parser.parseScriptArgument(depth, marker.span);
                    subscript = argument;
                    end = parser.nodeSpan(argument).end;
                },
                .superscript => {
                    if (superscript != null) {
                        return parser.fail(.duplicate_script, marker.span);
                    }
                    parser.cursor += 1;
                    const argument = try parser.parseScriptArgument(depth, marker.span);
                    superscript = argument;
                    end = parser.nodeSpan(argument).end;
                },
                else => break,
            }
        }

        const span: Span = .{ .start = parser.nodeSpan(base).start, .end = end };
        if (subscript) |subscript_node| {
            if (superscript) |superscript_node| {
                return parser.addNode(.{
                    .span = span,
                    .data = .{ .subsup = .{
                        .base = base,
                        .subscript = subscript_node,
                        .superscript = superscript_node,
                    } },
                });
            }
            return parser.addNode(.{
                .span = span,
                .data = .{ .subscript = .{ .base = base, .script = subscript_node } },
            });
        }
        if (superscript) |superscript_node| {
            return parser.addNode(.{
                .span = span,
                .data = .{ .superscript = .{ .base = base, .script = superscript_node } },
            });
        }
        return base;
    }

    fn parseScriptArgument(parser: *Parser, depth: u16, marker: Span) ParseError!NodeIndex {
        parser.skipIgnored();
        return switch (parser.current().kind) {
            .end_of_input, .close_group, .subscript, .superscript => parser.fail(.missing_argument, marker),
            else => parser.parsePrimary(depth),
        };
    }

    fn parseGroup(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const opening = parser.current();
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, opening.span);
        }
        parser.cursor += 1;

        const body = try parser.parseRow(depth + 1, opening.span.end, .{ .token = .{
            .closing_kind = .close_group,
            .opening_span = opening.span,
        } });
        const closing = parser.current();
        std.debug.assert(closing.kind == .close_group);
        parser.cursor += 1;
        return parser.addNode(.{
            .span = .{ .start = opening.span.start, .end = closing.span.end },
            .data = .{ .group = body },
        });
    }

    fn consumeLeaf(parser: *Parser, data: ast.Data) ParseError!NodeIndex {
        const current_token = parser.current();
        parser.cursor += 1;
        return parser.addNode(.{ .span = current_token.span, .data = data });
    }

    fn finishRow(
        parser: *Parser,
        children: *ArrayList(NodeIndex),
        span: Span,
    ) ParseError!NodeIndex {
        const start: u32 = @intCast(parser.child_indices.items.len);
        const len: u32 = @intCast(children.items.len);
        try parser.child_indices.appendSlice(parser.allocator, children.items);
        return parser.addNode(.{
            .span = span,
            .data = .{ .row = .{ .start = start, .len = len } },
        });
    }

    fn finishTableRow(
        parser: *Parser,
        cells: *ArrayList(NodeIndex),
        span: Span,
    ) ParseError!NodeIndex {
        const start: u32 = @intCast(parser.child_indices.items.len);
        const len: u32 = @intCast(cells.items.len);
        try parser.child_indices.appendSlice(parser.allocator, cells.items);
        return parser.addNode(.{
            .span = span,
            .data = .{ .table_row = .{ .cells = .{ .start = start, .len = len } } },
        });
    }

    fn addNode(parser: *Parser, node: Node) ParseError!NodeIndex {
        parser.node_count.consume(1) catch {
            return parser.fail(.too_many_nodes, node.span);
        };
        const index: NodeIndex = @intCast(parser.nodes.items.len);
        try parser.nodes.append(parser.allocator, node);
        return index;
    }

    fn nodeSpan(parser: Parser, index: NodeIndex) Span {
        const item_index: usize = @intCast(index);
        std.debug.assert(item_index < parser.nodes.items.len);
        return parser.nodes.items[item_index].span;
    }

    fn skipIgnored(parser: *Parser) void {
        while (true) {
            switch (parser.current().kind) {
                .whitespace, .comment => parser.cursor += 1,
                else => return,
            }
        }
    }

    fn isRightFenceCommand(parser: Parser, candidate: Token) bool {
        return parser.isCommand(candidate, "right");
    }

    fn isCommand(parser: Parser, candidate: Token, name: []const u8) bool {
        if (candidate.kind != .control_word) return false;
        const lexeme = candidate.lexeme(parser.source) orelse unreachable;
        return lexeme.len == name.len + 1 and lexeme[0] == '\\' and
            std.mem.eql(u8, lexeme[1..], name);
    }

    fn fail(parser: *Parser, code: DiagnosticCode, span: Span) ParseFailure {
        parser.failure = .{ .code = code, .span = span };
        return error.ParseFailure;
    }

    fn current(parser: Parser) Token {
        std.debug.assert(parser.cursor < parser.tokens.len);
        return parser.tokens[parser.cursor];
    }
};

fn tableKindForEnvironment(name: []const u8) ?ast.TableKind {
    if (std.mem.eql(u8, name, "array")) return .array;
    if (std.mem.eql(u8, name, "matrix")) return .matrix;
    if (std.mem.eql(u8, name, "pmatrix")) return .parenthesized_matrix;
    if (std.mem.eql(u8, name, "bmatrix")) return .bracketed_matrix;
    if (std.mem.eql(u8, name, "Bmatrix")) return .braced_matrix;
    if (std.mem.eql(u8, name, "vmatrix")) return .determinant;
    if (std.mem.eql(u8, name, "Vmatrix")) return .double_determinant;
    if (std.mem.eql(u8, name, "cases")) return .cases;
    if (std.mem.eql(u8, name, "aligned")) return .aligned;
    if (std.mem.eql(u8, name, "alignedat")) return .aligned_at;
    if (std.mem.eql(u8, name, "split")) return .split;
    if (std.mem.eql(u8, name, "gathered")) return .gathered;
    if (std.mem.eql(u8, name, "multline")) return .multline;
    if (std.mem.eql(u8, name, "smallmatrix")) return .small_matrix;
    return null;
}

/// Copies and tokenizes one expression, then builds its initial semantic tree.
/// The successful result owns all source, token, node, and child-index storage.
pub fn parseAlloc(
    allocator: Allocator,
    source: []const u8,
    limits: Limits,
) Allocator.Error!Result {
    return parseAllocWithProfile(allocator, source, limits, .core);
}

pub fn parseAllocWithProfile(
    allocator: Allocator,
    source: []const u8,
    limits: Limits,
    profile: Profile,
) Allocator.Error!Result {
    const lexical_result = try document.create(allocator, source, limits);
    switch (lexical_result) {
        .diagnostic => |failure| return .{ .diagnostic = failure },
        .document => |lexical_value| {
            var lexical = lexical_value;
            errdefer lexical.deinit();

            const tree_result = try parseTokensAlloc(
                allocator,
                lexical.source(),
                lexical.tokens(),
                limits,
                profile,
            );
            return switch (tree_result) {
                .diagnostic => |failure| diagnostic_result: {
                    lexical.deinit();
                    break :diagnostic_result .{ .diagnostic = failure };
                },
                .tree => |tree| .{ .document = .{
                    .lexical = lexical,
                    .syntax_tree = tree,
                } },
            };
        },
    }
}

fn parseTokensAlloc(
    allocator: Allocator,
    source: []const u8,
    tokens: []const Token,
    limits: Limits,
    profile: Profile,
) Allocator.Error!TreeResult {
    var parser = Parser.init(allocator, source, tokens, limits, profile);
    defer parser.deinit();

    const tree = parser.buildTree() catch |err| switch (err) {
        error.ParseFailure => return .{ .diagnostic = parser.failure.? },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return .{ .tree = tree };
}

fn expectParsed(result: Result) !ParsedDocument {
    return switch (result) {
        .document => |parsed| parsed,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

fn expectDiagnostic(result: Result, code: DiagnosticCode, span: Span) !void {
    const failure = switch (result) {
        .diagnostic => |diagnostic_value| diagnostic_value,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(code, failure.code);
    try std.testing.expectEqual(span, failure.span);
}

fn expectData(comptime tag: std.meta.Tag(ast.Data), node: *const Node) !void {
    try std.testing.expectEqual(tag, std.meta.activeTag(node.data));
}

fn expectSymbol(expected: Symbol, node: *const Node) !void {
    const actual = switch (node.data) {
        .symbol => |symbol| symbol,
        else => return error.ExpectedSymbol,
    };
    try std.testing.expectEqual(expected, actual);
}

fn expectGroupBody(tree: *const ast.Tree, index: NodeIndex) !NodeIndex {
    return switch (tree.node(index).?.data) {
        .group => |body| body,
        else => error.ExpectedGroup,
    };
}

test "parses leaf atoms into a root row" {
    var result = try parseAlloc(std.testing.allocator, "ab 12+α,", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();

    try std.testing.expectEqualStrings("ab 12+α,", parsed.source());
    try std.testing.expectEqual(@as(usize, 7), tree.nodeCount());
    const root = tree.node(tree.root()).?;
    try expectData(.row, root);
    try std.testing.expectEqual(Span{ .start = 0, .end = 9 }, root.span);
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqualSlices(NodeIndex, &.{ 0, 1, 2, 3, 4, 5 }, children);
    try expectData(.identifier, tree.node(children[0]).?);
    try expectData(.identifier, tree.node(children[1]).?);
    try expectData(.number, tree.node(children[2]).?);
    try expectData(.operator, tree.node(children[3]).?);
    try expectData(.identifier, tree.node(children[4]).?);
    try expectData(.punctuation, tree.node(children[5]).?);
}

test "parses nested groups with source spans" {
    var result = try parseAlloc(std.testing.allocator, "a{b+c}d", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();

    const root_children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqualSlices(NodeIndex, &.{ 0, 5, 6 }, root_children);
    const group = tree.node(root_children[1]).?;
    try expectData(.group, group);
    try std.testing.expectEqual(Span{ .start = 1, .end = 6 }, group.span);
    const body = switch (group.data) {
        .group => |index| index,
        else => unreachable,
    };
    try std.testing.expectEqualSlices(NodeIndex, &.{ 1, 2, 3 }, tree.rowChildren(body).?);
    try std.testing.expectEqual(Span{ .start = 2, .end = 5 }, tree.node(body).?.span);
}

test "parses registered symbol commands into semantic nodes" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\alpha+\\beta\\leq\\gamma",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;

    try std.testing.expectEqual(@as(usize, 5), children.len);
    try expectSymbol(.alpha, tree.node(children[0]).?);
    try expectData(.operator, tree.node(children[1]).?);
    try expectSymbol(.beta, tree.node(children[2]).?);
    try expectSymbol(.less_than_or_equal, tree.node(children[3]).?);
    try expectSymbol(.gamma, tree.node(children[4]).?);
    try std.testing.expectEqual(Span{ .start = 0, .end = 6 }, tree.node(children[0]).?.span);
}

test "registered symbols accept scripts and aliases share semantics" {
    var scripted_result = try parseAlloc(std.testing.allocator, "\\alpha_1", .{});
    defer scripted_result.deinit();
    const scripted = try expectParsed(scripted_result);
    const scripted_tree = scripted.tree();
    const scripted_children = scripted_tree.rowChildren(scripted_tree.root()).?;
    const subscript = switch (scripted_tree.node(scripted_children[0]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    try expectSymbol(.alpha, scripted_tree.node(subscript.base).?);
    try expectData(.number, scripted_tree.node(subscript.script).?);

    var aliases_result = try parseAlloc(std.testing.allocator, "\\le\\leq", .{});
    defer aliases_result.deinit();
    const aliases = try expectParsed(aliases_result);
    const aliases_tree = aliases.tree();
    const alias_children = aliases_tree.rowChildren(aliases_tree.root()).?;
    try expectSymbol(.less_than_or_equal, aliases_tree.node(alias_children[0]).?);
    try expectSymbol(.less_than_or_equal, aliases_tree.node(alias_children[1]).?);
}

test "limit modifiers follow operators and precede scripts" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\int\\limits_0^1+\\sum\\nolimits_{i=0}^n+\\lim\\limits_{x\\to0}",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    const integral = switch (tree.node(children[0]).?.data) {
        .subsup => |value| value,
        else => return error.ExpectedCombinedScripts,
    };
    const integral_modifier = switch (tree.node(integral.base).?.data) {
        .limit_modified => |value| value,
        else => return error.ExpectedLimitModifier,
    };
    try std.testing.expectEqual(command_registry.LimitModifier.limits, integral_modifier.modifier);
    const sum = switch (tree.node(children[2]).?.data) {
        .subsup => |value| value,
        else => return error.ExpectedCombinedScripts,
    };
    const sum_modifier = switch (tree.node(sum.base).?.data) {
        .limit_modified => |value| value,
        else => return error.ExpectedLimitModifier,
    };
    try std.testing.expectEqual(command_registry.LimitModifier.no_limits, sum_modifier.modifier);
    const limit = switch (tree.node(children[4]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const named_modifier = switch (tree.node(limit.base).?.data) {
        .limit_modified => |value| value,
        else => return error.ExpectedLimitModifier,
    };
    try std.testing.expectEqual(command_registry.LimitModifier.limits, named_modifier.modifier);

    var no_scripts = try parseAlloc(std.testing.allocator, "\\sum\\limits+x", .{});
    defer no_scripts.deinit();
    const no_scripts_parsed = try expectParsed(no_scripts);
    const no_scripts_tree = no_scripts_parsed.tree();
    try expectData(
        .limit_modified,
        no_scripts_tree.node(no_scripts_tree.rowChildren(no_scripts_tree.root()).?[0]).?,
    );
}

test "limit modifiers reject invalid positions and duplicates" {
    const cases = [_]struct { source: []const u8, span: Span }{
        .{ .source = "x\\limits_1", .span = .{ .start = 1, .end = 8 } },
        .{ .source = "\\limits_1", .span = .{ .start = 0, .end = 7 } },
        .{ .source = "\\sum\\limits\\nolimits_1", .span = .{ .start = 11, .end = 20 } },
        .{ .source = "\\sum_i\\limits", .span = .{ .start = 6, .end = 13 } },
    };
    for (cases) |case| {
        var result = try parseAlloc(std.testing.allocator, case.source, .{});
        defer result.deinit();
        try expectDiagnostic(result, .unexpected_token, case.span);
    }
}

test "parses expanded identifiers operators relations and aliases" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\Gamma \\in \\emptyset \\Rightarrow \\varphi \\cup \\nabla",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 7), children.len);
    try expectSymbol(.capital_gamma, tree.node(children[0]).?);
    try expectSymbol(.element_of, tree.node(children[1]).?);
    try expectSymbol(.empty_set, tree.node(children[2]).?);
    try expectSymbol(.double_right_arrow, tree.node(children[3]).?);
    try expectSymbol(.variant_phi, tree.node(children[4]).?);
    try expectSymbol(.set_union, tree.node(children[5]).?);
    try expectSymbol(.nabla, tree.node(children[6]).?);

    var aliases_result = try parseAlloc(std.testing.allocator, "\\gets\\leftarrow\\to\\rightarrow\\land\\wedge\\lor\\vee", .{});
    defer aliases_result.deinit();
    const aliases = try expectParsed(aliases_result);
    const alias_tree = aliases.tree();
    const alias_children = alias_tree.rowChildren(alias_tree.root()).?;
    try std.testing.expectEqual(@as(usize, 8), alias_children.len);
    try expectSymbol(.left_arrow, alias_tree.node(alias_children[0]).?);
    try expectSymbol(.left_arrow, alias_tree.node(alias_children[1]).?);
    try expectSymbol(.right_arrow, alias_tree.node(alias_children[2]).?);
    try expectSymbol(.right_arrow, alias_tree.node(alias_children[3]).?);
    try expectSymbol(.logical_and, alias_tree.node(alias_children[4]).?);
    try expectSymbol(.logical_and, alias_tree.node(alias_children[5]).?);
    try expectSymbol(.logical_or, alias_tree.node(alias_children[6]).?);
    try expectSymbol(.logical_or, alias_tree.node(alias_children[7]).?);
}

test "parses large operators with semantic scripts" {
    var result = try parseAlloc(std.testing.allocator, "\\sum_{i=0}^n+\\int_0^1", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 3), children.len);

    const sum_scripts = switch (tree.node(children[0]).?.data) {
        .subsup => |value| value,
        else => return error.ExpectedCombinedScripts,
    };
    try expectSymbol(.summation, tree.node(sum_scripts.base).?);
    try expectData(.group, tree.node(sum_scripts.subscript).?);
    try expectData(.identifier, tree.node(sum_scripts.superscript).?);

    const integral_scripts = switch (tree.node(children[2]).?.data) {
        .subsup => |value| value,
        else => return error.ExpectedCombinedScripts,
    };
    try expectSymbol(.integral, tree.node(integral_scripts.base).?);
    try expectData(.number, tree.node(integral_scripts.subscript).?);
    try expectData(.number, tree.node(integral_scripts.superscript).?);
}

test "parses fractions with semantic numerator and denominator" {
    const source = "\\frac{a+1}{\\beta_2}";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const root_children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 1), root_children.len);

    const fraction_node = tree.node(root_children[0]).?;
    try expectData(.fraction, fraction_node);
    try std.testing.expectEqual(Span{ .start = 0, .end = source.len }, fraction_node.span);
    const fraction = switch (fraction_node.data) {
        .fraction => |value| value,
        else => unreachable,
    };

    const numerator_body = try expectGroupBody(tree, fraction.numerator);
    try std.testing.expectEqual(@as(usize, 3), tree.rowChildren(numerator_body).?.len);
    const denominator_body = try expectGroupBody(tree, fraction.denominator);
    const denominator_children = tree.rowChildren(denominator_body).?;
    try std.testing.expectEqual(@as(usize, 1), denominator_children.len);
    const denominator_script = switch (tree.node(denominator_children[0]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    try expectSymbol(.beta, tree.node(denominator_script.base).?);
    try expectData(.number, tree.node(denominator_script.script).?);
}

test "parses nested and scripted fractions" {
    var nested_result = try parseAlloc(std.testing.allocator, "\\frac{1}{\\frac{2}{3}}", .{});
    defer nested_result.deinit();
    const nested = try expectParsed(nested_result);
    const nested_tree = nested.tree();
    const outer_node = nested_tree.node(nested_tree.rowChildren(nested_tree.root()).?[0]).?;
    const outer = switch (outer_node.data) {
        .fraction => |value| value,
        else => return error.ExpectedFraction,
    };
    const denominator_body = try expectGroupBody(nested_tree, outer.denominator);
    const denominator_children = nested_tree.rowChildren(denominator_body).?;
    try std.testing.expectEqual(@as(usize, 1), denominator_children.len);
    try expectData(.fraction, nested_tree.node(denominator_children[0]).?);

    var scripted_result = try parseAlloc(std.testing.allocator, "\\frac{a}{b}^2", .{});
    defer scripted_result.deinit();
    const scripted = try expectParsed(scripted_result);
    const scripted_tree = scripted.tree();
    const scripted_node = scripted_tree.node(scripted_tree.rowChildren(scripted_tree.root()).?[0]).?;
    const superscript = switch (scripted_node.data) {
        .superscript => |value| value,
        else => return error.ExpectedSuperscript,
    };
    try expectData(.fraction, scripted_tree.node(superscript.base).?);
    try expectData(.number, scripted_tree.node(superscript.script).?);
}

test "fractions accept ignored input before empty groups" {
    const source = "\\frac % numerator\n {} % denominator\n { }";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const fraction_node = tree.node(tree.rowChildren(tree.root()).?[0]).?;
    const fraction = switch (fraction_node.data) {
        .fraction => |value| value,
        else => return error.ExpectedFraction,
    };
    const numerator_body = try expectGroupBody(tree, fraction.numerator);
    const denominator_body = try expectGroupBody(tree, fraction.denominator);
    try std.testing.expectEqual(@as(usize, 0), tree.rowChildren(numerator_body).?.len);
    try std.testing.expectEqual(@as(usize, 0), tree.rowChildren(denominator_body).?.len);
    try std.testing.expectEqual(Span{ .start = 0, .end = source.len }, fraction_node.span);
}

test "fractions require two brace-group arguments" {
    var missing_both = try parseAlloc(std.testing.allocator, "\\frac", .{});
    defer missing_both.deinit();
    try expectDiagnostic(missing_both, .missing_argument, .{ .start = 5, .end = 5 });

    var missing_denominator = try parseAlloc(std.testing.allocator, "\\frac{x}", .{});
    defer missing_denominator.deinit();
    try expectDiagnostic(missing_denominator, .missing_argument, .{ .start = 8, .end = 8 });

    var ungrouped_numerator = try parseAlloc(std.testing.allocator, "\\frac x{y}", .{});
    defer ungrouped_numerator.deinit();
    try expectDiagnostic(ungrouped_numerator, .missing_argument, .{ .start = 6, .end = 7 });

    var ungrouped_denominator = try parseAlloc(std.testing.allocator, "\\frac{x}y", .{});
    defer ungrouped_denominator.deinit();
    try expectDiagnostic(ungrouped_denominator, .missing_argument, .{ .start = 8, .end = 9 });
}

test "fraction variants preserve their semantic presentation kind" {
    const cases = [_]struct { source: []const u8, kind: command_registry.FractionKind }{
        .{ .source = "\\frac{n}{k}", .kind = .standard },
        .{ .source = "\\dfrac{n}{k}", .kind = .display },
        .{ .source = "\\tfrac{n}{k}", .kind = .text },
        .{ .source = "\\binom{n}{k}", .kind = .binomial },
    };
    for (cases) |case| {
        var result = try parseAlloc(std.testing.allocator, case.source, .{});
        defer result.deinit();
        const parsed = try expectParsed(result);
        const fraction = switch (parsed.tree().node(parsed.tree().rowChildren(parsed.tree().root()).?[0]).?.data) {
            .fraction => |value| value,
            else => return error.ExpectedFraction,
        };
        try std.testing.expectEqual(case.kind, fraction.kind);
    }
}

test "parses square and indexed roots semantically" {
    var square_result = try parseAlloc(std.testing.allocator, "\\sqrt{x+1}", .{});
    defer square_result.deinit();
    const square = try expectParsed(square_result);
    const square_tree = square.tree();
    const square_node = square_tree.node(square_tree.rowChildren(square_tree.root()).?[0]).?;
    const square_root = switch (square_node.data) {
        .root => |value| value,
        else => return error.ExpectedRoot,
    };
    try std.testing.expectEqual(@as(?NodeIndex, null), square_root.index);
    const square_body = try expectGroupBody(square_tree, square_root.radicand);
    try std.testing.expectEqual(@as(usize, 3), square_tree.rowChildren(square_body).?.len);
    try std.testing.expectEqual(Span{ .start = 0, .end = 10 }, square_node.span);

    const indexed_source = "\\sqrt[3]{x}";
    var indexed_result = try parseAlloc(std.testing.allocator, indexed_source, .{});
    defer indexed_result.deinit();
    const indexed = try expectParsed(indexed_result);
    const indexed_tree = indexed.tree();
    const indexed_node = indexed_tree.node(indexed_tree.rowChildren(indexed_tree.root()).?[0]).?;
    const indexed_root = switch (indexed_node.data) {
        .root => |value| value,
        else => return error.ExpectedRoot,
    };
    const index = indexed_root.index orelse return error.ExpectedRootIndex;
    const index_children = indexed_tree.rowChildren(index).?;
    try std.testing.expectEqual(@as(usize, 1), index_children.len);
    try expectData(.number, indexed_tree.node(index_children[0]).?);
    try expectData(.group, indexed_tree.node(indexed_root.radicand).?);
    try std.testing.expectEqual(Span{ .start = 0, .end = indexed_source.len }, indexed_node.span);
}

test "parses nested and scripted roots" {
    var nested_result = try parseAlloc(std.testing.allocator, "\\sqrt{\\sqrt[3]{x}}", .{});
    defer nested_result.deinit();
    const nested = try expectParsed(nested_result);
    const nested_tree = nested.tree();
    const outer_node = nested_tree.node(nested_tree.rowChildren(nested_tree.root()).?[0]).?;
    const outer = switch (outer_node.data) {
        .root => |value| value,
        else => return error.ExpectedRoot,
    };
    const radicand_body = try expectGroupBody(nested_tree, outer.radicand);
    const radicand_children = nested_tree.rowChildren(radicand_body).?;
    try std.testing.expectEqual(@as(usize, 1), radicand_children.len);
    try expectData(.root, nested_tree.node(radicand_children[0]).?);

    var scripted_result = try parseAlloc(std.testing.allocator, "\\sqrt{x}_i^2", .{});
    defer scripted_result.deinit();
    const scripted = try expectParsed(scripted_result);
    const scripted_tree = scripted.tree();
    const scripted_node = scripted_tree.node(scripted_tree.rowChildren(scripted_tree.root()).?[0]).?;
    const scripts = switch (scripted_node.data) {
        .subsup => |value| value,
        else => return error.ExpectedCombinedScripts,
    };
    try expectData(.root, scripted_tree.node(scripts.base).?);
    try expectData(.identifier, scripted_tree.node(scripts.subscript).?);
    try expectData(.number, scripted_tree.node(scripts.superscript).?);
}

test "roots accept ignored input and empty arguments" {
    const source = "\\sqrt % index\n [ ] % radicand\n { }";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const root_node = tree.node(tree.rowChildren(tree.root()).?[0]).?;
    const root = switch (root_node.data) {
        .root => |value| value,
        else => return error.ExpectedRoot,
    };
    try std.testing.expectEqual(@as(usize, 0), tree.rowChildren(root.index.?).?.len);
    const radicand_body = try expectGroupBody(tree, root.radicand);
    try std.testing.expectEqual(@as(usize, 0), tree.rowChildren(radicand_body).?.len);
    try std.testing.expectEqual(Span{ .start = 0, .end = source.len }, root_node.span);
}

test "roots require a closed optional index and brace-group radicand" {
    var missing_radicand = try parseAlloc(std.testing.allocator, "\\sqrt", .{});
    defer missing_radicand.deinit();
    try expectDiagnostic(missing_radicand, .missing_argument, .{ .start = 5, .end = 5 });

    var ungrouped_radicand = try parseAlloc(std.testing.allocator, "\\sqrt x", .{});
    defer ungrouped_radicand.deinit();
    try expectDiagnostic(ungrouped_radicand, .missing_argument, .{ .start = 6, .end = 7 });

    var indexed_missing_radicand = try parseAlloc(std.testing.allocator, "\\sqrt[3]", .{});
    defer indexed_missing_radicand.deinit();
    try expectDiagnostic(indexed_missing_radicand, .missing_argument, .{ .start = 8, .end = 8 });

    var indexed_ungrouped_radicand = try parseAlloc(std.testing.allocator, "\\sqrt[3]x", .{});
    defer indexed_ungrouped_radicand.deinit();
    try expectDiagnostic(indexed_ungrouped_radicand, .missing_argument, .{ .start = 8, .end = 9 });

    var unclosed_index = try parseAlloc(std.testing.allocator, "\\sqrt[3{x}", .{});
    defer unclosed_index.deinit();
    try expectDiagnostic(unclosed_index, .unclosed_group, .{ .start = 5, .end = 6 });

    var mismatched_index = try parseAlloc(std.testing.allocator, "\\sqrt[3}{x}", .{});
    defer mismatched_index.deinit();
    try expectDiagnostic(mismatched_index, .unexpected_token, .{ .start = 7, .end = 8 });
}

test "parses verbatim plain text and attaches scripts" {
    const source = "\\text{speed & distance [m/s]}_0";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const scripted_node = tree.node(tree.rowChildren(tree.root()).?[0]).?;
    const script = switch (scripted_node.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const text_node = tree.node(script.base).?;
    const content_span = switch (text_node.data) {
        .text => |value| value,
        else => return error.ExpectedText,
    };
    try std.testing.expectEqual(Span{ .start = 0, .end = 29 }, text_node.span);
    try std.testing.expectEqualStrings("speed & distance [m/s]", contentSpanSlice(parsed.source(), content_span));
    try expectData(.number, tree.node(script.script).?);
}

test "text preserves whitespace comments and empty content" {
    const source = "\\text{  plain % text\n }";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const text_node = tree.node(tree.rowChildren(tree.root()).?[0]).?;
    const content_span = switch (text_node.data) {
        .text => |value| value,
        else => return error.ExpectedText,
    };
    try std.testing.expectEqualStrings("  plain % text\n ", contentSpanSlice(parsed.source(), content_span));

    var empty_result = try parseAlloc(std.testing.allocator, "\\text{}", .{});
    defer empty_result.deinit();
    const empty = try expectParsed(empty_result);
    const empty_tree = empty.tree();
    const empty_node = empty_tree.node(empty_tree.rowChildren(empty_tree.root()).?[0]).?;
    const empty_span = switch (empty_node.data) {
        .text => |value| value,
        else => return error.ExpectedText,
    };
    try std.testing.expect(empty_span.isEmpty());
}

test "text requires a flat brace group" {
    var missing = try parseAlloc(std.testing.allocator, "\\text", .{});
    defer missing.deinit();
    try expectDiagnostic(missing, .missing_argument, .{ .start = 5, .end = 5 });

    var ungrouped = try parseAlloc(std.testing.allocator, "\\text x", .{});
    defer ungrouped.deinit();
    try expectDiagnostic(ungrouped, .missing_argument, .{ .start = 6, .end = 7 });

    var unclosed = try parseAlloc(std.testing.allocator, "\\text{plain", .{});
    defer unclosed.deinit();
    try expectDiagnostic(unclosed, .unclosed_group, .{ .start = 5, .end = 6 });

    var nested = try parseAlloc(std.testing.allocator, "\\text{a{b}}", .{});
    defer nested.deinit();
    try expectDiagnostic(nested, .unexpected_token, .{ .start = 7, .end = 8 });

    var command = try parseAlloc(std.testing.allocator, "\\text{a \\alpha}", .{});
    defer command.deinit();
    try expectDiagnostic(command, .unsupported_command, .{ .start = 8, .end = 14 });
}

test "operatorname parses flat upright text and attaches scripts" {
    const source = "\\operatorname{rank}_A";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const script = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const name = switch (tree.node(script.base).?.data) {
        .operator_name => |value| value,
        else => return error.ExpectedOperatorName,
    };
    try std.testing.expectEqualStrings("rank", contentSpanSlice(parsed.source(), name));

    var embedded = try parseAlloc(std.testing.allocator, "\\operatorname{\\alpha}", .{});
    defer embedded.deinit();
    try expectDiagnostic(embedded, .unsupported_command, .{ .start = 14, .end = 20 });
}

test "starred operatorname and mathop create display-limit operators" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\operatorname*{argmax}_{x}+\\mathop{F}\\nolimits_n",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;

    const custom_script = switch (tree.node(children[0]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const custom_operator = switch (tree.node(custom_script.base).?.data) {
        .math_operator => |value| value,
        else => return error.ExpectedMathOperator,
    };
    try std.testing.expectEqual(
        command_registry.LimitBehavior.display_limits,
        custom_operator.limit_behavior,
    );
    try expectData(.operator_name, tree.node(custom_operator.body).?);

    const promoted_script = switch (tree.node(children[2]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const modifier = switch (tree.node(promoted_script.base).?.data) {
        .limit_modified => |value| value,
        else => return error.ExpectedLimitModifier,
    };
    try std.testing.expectEqual(command_registry.LimitModifier.no_limits, modifier.modifier);
    try expectData(.math_operator, tree.node(modifier.base).?);

    var missing_group = try parseAlloc(std.testing.allocator, "\\mathop x", .{});
    defer missing_group.deinit();
    try expectDiagnostic(missing_group, .missing_argument, .{ .start = 8, .end = 9 });
}

test "pmod requires one brace-group argument" {
    var result = try parseAlloc(std.testing.allocator, "a\\pmod{n}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const modulo = tree.node(tree.rowChildren(tree.root()).?[1]).?;
    const body = switch (modulo.data) {
        .parenthesized_modulo => |value| value,
        else => return error.ExpectedParenthesizedModulo,
    };
    try expectData(.group, tree.node(body).?);

    var missing = try parseAlloc(std.testing.allocator, "\\pmod n", .{});
    defer missing.deinit();
    try expectDiagnostic(missing, .missing_argument, .{ .start = 6, .end = 7 });
}

test "substack parses bounded one-column rows" {
    var result = try parseAlloc(std.testing.allocator, "\\sum_{\\substack{i=0\\\\j<n}}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const sum_script = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const stack_group = try expectGroupBody(tree, sum_script.script);
    const stack = switch (tree.node(tree.rowChildren(stack_group).?[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.substack, stack.kind);
    const rows = tree.children(stack.rows).?;
    try std.testing.expectEqual(@as(usize, 2), rows.len);
    try std.testing.expectEqual(@as(usize, 1), tree.tableCells(rows[0]).?.len);
    try std.testing.expectEqual(@as(usize, 1), tree.tableCells(rows[1]).?.len);

    var alignment = try parseAlloc(std.testing.allocator, "\\substack{a&b}", .{});
    defer alignment.deinit();
    try expectDiagnostic(alignment, .unexpected_token, .{ .start = 11, .end = 12 });

    var too_many_rows = try parseAlloc(
        std.testing.allocator,
        "\\substack{a\\\\b}",
        .{ .max_matrix_rows = 1 },
    );
    defer too_many_rows.deinit();
    try std.testing.expectEqual(
        DiagnosticCode.too_many_matrix_rows,
        switch (too_many_rows) {
            .diagnostic => |failure| failure.code,
            .document => return error.ExpectedDiagnostic,
        },
    );

    var missing = try parseAlloc(std.testing.allocator, "\\substack x", .{});
    defer missing.deinit();
    try expectDiagnostic(missing, .missing_argument, .{ .start = 10, .end = 11 });
}

test "parses over and under structures in semantic order" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\overline{x}+\\underline{y}+\\overset{!}{=}+\\underset{i}{\\sum}",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 7), children.len);
    try expectData(.overline, tree.node(children[0]).?);
    try expectData(.underline, tree.node(children[2]).?);

    const over = switch (tree.node(children[4]).?.data) {
        .overset => |value| value,
        else => return error.ExpectedOverset,
    };
    try expectData(.group, tree.node(over.base).?);
    try expectData(.group, tree.node(over.annotation).?);
    const over_base = try expectGroupBody(tree, over.base);
    try expectData(.operator, tree.node(tree.rowChildren(over_base).?[0]).?);
    const over_annotation = try expectGroupBody(tree, over.annotation);
    try expectData(.punctuation, tree.node(tree.rowChildren(over_annotation).?[0]).?);

    const under = switch (tree.node(children[6]).?.data) {
        .underset => |value| value,
        else => return error.ExpectedUnderset,
    };
    const under_base = try expectGroupBody(tree, under.base);
    try expectSymbol(.summation, tree.node(tree.rowChildren(under_base).?[0]).?);
}

test "over and under structures nest and accept scripts" {
    var result = try parseAlloc(std.testing.allocator, "\\overline{\\underline{x}}^2", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const scripted = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .superscript => |value| value,
        else => return error.ExpectedSuperscript,
    };
    const overline = tree.node(scripted.base).?;
    const overline_body = switch (overline.data) {
        .overline => |value| value,
        else => return error.ExpectedOverline,
    };
    const body = try expectGroupBody(tree, overline_body);
    try expectData(.underline, tree.node(tree.rowChildren(body).?[0]).?);
}

test "over and under structures require brace-group arguments" {
    var missing_overline = try parseAlloc(std.testing.allocator, "\\overline", .{});
    defer missing_overline.deinit();
    try expectDiagnostic(missing_overline, .missing_argument, .{ .start = 9, .end = 9 });

    var missing_annotation = try parseAlloc(std.testing.allocator, "\\overset", .{});
    defer missing_annotation.deinit();
    try expectDiagnostic(missing_annotation, .missing_argument, .{ .start = 8, .end = 8 });

    var missing_base = try parseAlloc(std.testing.allocator, "\\overset{a}", .{});
    defer missing_base.deinit();
    try expectDiagnostic(missing_base, .missing_argument, .{ .start = 11, .end = 11 });

    var ungrouped_base = try parseAlloc(std.testing.allocator, "\\underset{a}x", .{});
    defer ungrouped_base.deinit();
    try expectDiagnostic(ungrouped_base, .missing_argument, .{ .start = 12, .end = 13 });
}

test "overbrace and underbrace require grouped bodies and accept scripts" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\overbrace{x+y}^{n}+\\underbrace{a+b}_{m}",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    const over = switch (tree.node(children[0]).?.data) {
        .superscript => |value| value,
        else => return error.ExpectedSuperscript,
    };
    try expectData(.overbrace, tree.node(over.base).?);
    const under = switch (tree.node(children[2]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    try expectData(.underbrace, tree.node(under.base).?);
}

test "parses accents and named operators as semantic atoms" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\hat{x}+\\vec{y}+\\bar{z}+\\tilde{a}+\\dot{b}+\\ddot{c}+\\sin^2+\\lim_i",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 15), children.len);

    const expected_accents = [_]command_registry.Accent{
        .hat,
        .vector,
        .bar,
        .tilde,
        .dot,
        .double_dot,
    };
    for (expected_accents, 0..) |expected, index| {
        const accent = switch (tree.node(children[index * 2]).?.data) {
            .accent => |value| value,
            else => return error.ExpectedAccent,
        };
        try std.testing.expectEqual(expected, accent.kind);
        try expectData(.group, tree.node(accent.body).?);
    }

    const sin_scripts = switch (tree.node(children[12]).?.data) {
        .superscript => |value| value,
        else => return error.ExpectedSuperscript,
    };
    try std.testing.expectEqual(
        command_registry.NamedOperator.sin,
        switch (tree.node(sin_scripts.base).?.data) {
            .named_operator => |value| value,
            else => return error.ExpectedNamedOperator,
        },
    );
    const lim_scripts = switch (tree.node(children[14]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    try std.testing.expectEqual(
        command_registry.NamedOperator.lim,
        switch (tree.node(lim_scripts.base).?.data) {
            .named_operator => |value| value,
            else => return error.ExpectedNamedOperator,
        },
    );
}

test "accents accept grouped or single-atom bodies" {
    var missing = try parseAlloc(std.testing.allocator, "\\hat", .{});
    defer missing.deinit();
    try expectDiagnostic(missing, .missing_argument, .{ .start = 4, .end = 4 });

    var ungrouped = try parseAlloc(std.testing.allocator, "\\vec x", .{});
    defer ungrouped.deinit();
    const parsed = try expectParsed(ungrouped);
    const tree = parsed.tree();
    const accent = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .accent => |value| value,
        else => return error.ExpectedAccent,
    };
    try expectData(.identifier, tree.node(accent.body).?);
}

test "wide accents preserve their semantic kinds" {
    var result = try parseAlloc(std.testing.allocator, "\\widehat{xyz}+\\widetilde x", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    const wide_hat = switch (tree.node(children[0]).?.data) {
        .accent => |value| value,
        else => return error.ExpectedAccent,
    };
    const wide_tilde = switch (tree.node(children[2]).?.data) {
        .accent => |value| value,
        else => return error.ExpectedAccent,
    };
    try std.testing.expectEqual(command_registry.Accent.wide_hat, wide_hat.kind);
    try std.testing.expectEqual(command_registry.Accent.wide_tilde, wide_tilde.kind);
}

test "math size commands scope one primary atom" {
    var result = try parseAlloc(std.testing.allocator, "\\tiny x+\\Huge{y+z}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    const tiny = switch (tree.node(children[0]).?.data) {
        .math_size => |value| value,
        else => return error.ExpectedMathSize,
    };
    try std.testing.expectEqual(command_registry.MathSize.tiny, tiny.kind);
    try expectData(.identifier, tree.node(tiny.body).?);
    const huge = switch (tree.node(children[2]).?.data) {
        .math_size => |value| value,
        else => return error.ExpectedMathSize,
    };
    try std.testing.expectEqual(command_registry.MathSize.huge_2, huge.kind);
    try expectData(.group, tree.node(huge.body).?);
}

test "math color commands accept only fixed names and grouped bodies" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\textcolor{red}{x}+\\color{grey}{y}",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    const red = switch (tree.node(children[0]).?.data) {
        .math_color => |value| value,
        else => return error.ExpectedMathColor,
    };
    try std.testing.expectEqual(command_registry.MathColor.red, red.kind);
    const gray = switch (tree.node(children[2]).?.data) {
        .math_color => |value| value,
        else => return error.ExpectedMathColor,
    };
    try std.testing.expectEqual(command_registry.MathColor.gray, gray.kind);

    const invalid_cases = [_][]const u8{
        "\\textcolor{#fff}{x}",
        "\\textcolor{rgb}{x}",
        "\\textcolor{red}x",
        "\\color{}{x}",
    };
    for (invalid_cases) |source| {
        var invalid = try parseAlloc(std.testing.allocator, source, .{});
        defer invalid.deinit();
        try std.testing.expect(switch (invalid) {
            .diagnostic => true,
            .document => false,
        });
    }
}

test "math alphabet commands require and scope a brace-group body" {
    var result = try parseAlloc(std.testing.allocator, "\\mathbf{Ax1}y", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const root_children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 2), root_children.len);

    const alphabet_node = tree.node(root_children[0]).?;
    const alphabet = switch (alphabet_node.data) {
        .math_alphabet => |value| value,
        else => return error.ExpectedMathAlphabet,
    };
    try std.testing.expectEqual(command_registry.MathAlphabet.bold, alphabet.kind);
    try std.testing.expectEqual(Span{ .start = 0, .end = 12 }, alphabet_node.span);
    try expectData(.group, tree.node(alphabet.body).?);
    try expectData(.identifier, tree.node(root_children[1]).?);

    var missing = try parseAlloc(std.testing.allocator, "\\mathbb R", .{});
    defer missing.deinit();
    try expectDiagnostic(missing, .missing_argument, .{ .start = 8, .end = 9 });
}

test "math style commands accept grouped or single-primary bodies" {
    var result = try parseAlloc(
        std.testing.allocator,
        "\\displaystyle\\sum_i+\\textstyle{x}+\\scriptstyle y+\\scriptscriptstyle{z}",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 7), children.len);
    const first_scripts = switch (tree.node(children[0]).?.data) {
        .subscript => |value| value,
        else => return error.ExpectedSubscript,
    };
    const first = switch (tree.node(first_scripts.base).?.data) {
        .math_style => |value| value,
        else => return error.ExpectedMathStyle,
    };
    try std.testing.expectEqual(command_registry.MathStyle.display, first.kind);
    try expectSymbol(.summation, tree.node(first.body).?);
}

test "parses paired fences and semantic delimiters" {
    var result = try parseAlloc(std.testing.allocator, "\\left(x+1\\right)", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const fence_node = tree.node(tree.rowChildren(tree.root()).?[0]).?;
    const fence = switch (fence_node.data) {
        .fence => |value| value,
        else => return error.ExpectedFence,
    };
    try std.testing.expectEqual(ast.FenceDelimiter.left_parenthesis, fence.left);
    try std.testing.expectEqual(ast.FenceDelimiter.right_parenthesis, fence.right);
    try std.testing.expectEqual(@as(usize, 3), tree.rowChildren(fence.body).?.len);
    try std.testing.expectEqual(Span{ .start = 0, .end = 16 }, fence_node.span);

    var braces_result = try parseAlloc(std.testing.allocator, "\\left\\{x\\right\\}", .{});
    defer braces_result.deinit();
    const braces = try expectParsed(braces_result);
    const braces_tree = braces.tree();
    const brace_fence = switch (braces_tree.node(braces_tree.rowChildren(braces_tree.root()).?[0]).?.data) {
        .fence => |value| value,
        else => return error.ExpectedFence,
    };
    try std.testing.expectEqual(ast.FenceDelimiter.left_brace, brace_fence.left);
    try std.testing.expectEqual(ast.FenceDelimiter.right_brace, brace_fence.right);
}

test "fences nest and accept scripts" {
    var result = try parseAlloc(std.testing.allocator, "\\left[\\frac{1}{\\left(x\\right)}\\right]^2", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const scripted = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .superscript => |value| value,
        else => return error.ExpectedSuperscript,
    };
    const outer = switch (tree.node(scripted.base).?.data) {
        .fence => |value| value,
        else => return error.ExpectedFence,
    };
    try std.testing.expectEqual(ast.FenceDelimiter.left_bracket, outer.left);
    try std.testing.expectEqual(ast.FenceDelimiter.right_bracket, outer.right);
    const outer_children = tree.rowChildren(outer.body).?;
    try std.testing.expectEqual(@as(usize, 1), outer_children.len);
    try expectData(.fraction, tree.node(outer_children[0]).?);
}

test "parses angle floor ceiling and double-vertical fences" {
    const cases = [_]struct {
        source: []const u8,
        left: ast.FenceDelimiter,
        right: ast.FenceDelimiter,
    }{
        .{ .source = "\\left\\langle x\\right\\rangle", .left = .left_angle, .right = .right_angle },
        .{ .source = "\\left\\lfloor x\\right\\rfloor", .left = .left_floor, .right = .right_floor },
        .{ .source = "\\left\\lceil x\\right\\rceil", .left = .left_ceiling, .right = .right_ceiling },
        .{ .source = "\\left\\Vert x\\right\\Vert", .left = .double_vertical, .right = .double_vertical },
    };
    for (cases) |case| {
        var result = try parseAlloc(std.testing.allocator, case.source, .{});
        defer result.deinit();
        const parsed = try expectParsed(result);
        const fence = switch (parsed.tree().node(parsed.tree().rowChildren(parsed.tree().root()).?[0]).?.data) {
            .fence => |value| value,
            else => return error.ExpectedFence,
        };
        try std.testing.expectEqual(case.left, fence.left);
        try std.testing.expectEqual(case.right, fence.right);
    }
}

test "reports fence pairing and delimiter diagnostics" {
    var unmatched = try parseAlloc(std.testing.allocator, "\\right)", .{});
    defer unmatched.deinit();
    try expectDiagnostic(unmatched, .unmatched_right, .{ .start = 0, .end = 6 });

    var unclosed = try parseAlloc(std.testing.allocator, "\\left(x", .{});
    defer unclosed.deinit();
    try expectDiagnostic(unclosed, .unclosed_fence, .{ .start = 0, .end = 5 });

    var missing_left = try parseAlloc(std.testing.allocator, "\\left x\\right)", .{});
    defer missing_left.deinit();
    try expectDiagnostic(missing_left, .invalid_fence_delimiter, .{ .start = 6, .end = 7 });

    var wrong_left = try parseAlloc(std.testing.allocator, "\\left) x \\right)", .{});
    defer wrong_left.deinit();
    try expectDiagnostic(wrong_left, .invalid_fence_delimiter, .{ .start = 5, .end = 6 });

    var wrong_right = try parseAlloc(std.testing.allocator, "\\left(x\\right(", .{});
    defer wrong_right.deinit();
    try expectDiagnostic(wrong_right, .invalid_fence_delimiter, .{ .start = 13, .end = 14 });

    var missing_right = try parseAlloc(std.testing.allocator, "\\left(x\\right", .{});
    defer missing_right.deinit();
    try expectDiagnostic(missing_right, .invalid_fence_delimiter, .{ .start = 13, .end = 13 });
}

test "parses explicit spacing commands with semantic widths" {
    var result = try parseAlloc(
        std.testing.allocator,
        "a\\,b\\:c\\;d\\!e\\ f\\quad g\\qquad h",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 15), children.len);
    const expected = [_]command_registry.Spacing{
        .thin,
        .medium,
        .thick,
        .negative_thin,
        .interword,
        .quad,
        .double_quad,
    };
    for (expected, 0..) |spacing, index| {
        const spacing_node = tree.node(children[index * 2 + 1]).?;
        const actual = switch (spacing_node.data) {
            .spacing => |value| value,
            else => return error.ExpectedSpacing,
        };
        try std.testing.expectEqual(spacing, actual);
    }
}

test "spacing commands cannot take scripts" {
    var result = try parseAlloc(std.testing.allocator, "\\quad^2", .{});
    defer result.deinit();
    try expectDiagnostic(result, .unexpected_token, .{ .start = 5, .end = 6 });
}

test "parses individual superscript and subscript nodes" {
    var superscript_result = try parseAlloc(std.testing.allocator, "x^2", .{});
    defer superscript_result.deinit();
    const superscript_parsed = try expectParsed(superscript_result);
    const superscript_tree = superscript_parsed.tree();
    const superscript_root = superscript_tree.rowChildren(superscript_tree.root()).?;
    try std.testing.expectEqual(@as(usize, 1), superscript_root.len);
    const superscript_node = superscript_tree.node(superscript_root[0]).?;
    try expectData(.superscript, superscript_node);
    try std.testing.expectEqual(Span{ .start = 0, .end = 3 }, superscript_node.span);
    const superscript = switch (superscript_node.data) {
        .superscript => |value| value,
        else => unreachable,
    };
    try expectData(.identifier, superscript_tree.node(superscript.base).?);
    try expectData(.number, superscript_tree.node(superscript.script).?);

    var subscript_result = try parseAlloc(std.testing.allocator, "x_2", .{});
    defer subscript_result.deinit();
    const subscript_parsed = try expectParsed(subscript_result);
    const subscript_tree = subscript_parsed.tree();
    const subscript_root = subscript_tree.rowChildren(subscript_tree.root()).?;
    const subscript_node = subscript_tree.node(subscript_root[0]).?;
    try expectData(.subscript, subscript_node);
    const subscript = switch (subscript_node.data) {
        .subscript => |value| value,
        else => unreachable,
    };
    try expectData(.identifier, subscript_tree.node(subscript.base).?);
    try expectData(.number, subscript_tree.node(subscript.script).?);
}

test "stores either combined-script order in named fields" {
    var sub_first_result = try parseAlloc(std.testing.allocator, "x_2^3", .{});
    defer sub_first_result.deinit();
    const sub_first_parsed = try expectParsed(sub_first_result);
    const sub_first_tree = sub_first_parsed.tree();
    const sub_first_root = sub_first_tree.rowChildren(sub_first_tree.root()).?;
    const sub_first_node = sub_first_tree.node(sub_first_root[0]).?;
    try expectData(.subsup, sub_first_node);
    const sub_first = switch (sub_first_node.data) {
        .subsup => |value| value,
        else => unreachable,
    };
    try std.testing.expectEqual(Span{ .start = 0, .end = 5 }, sub_first_node.span);
    try std.testing.expectEqual(Span{ .start = 2, .end = 3 }, sub_first_tree.node(sub_first.subscript).?.span);
    try std.testing.expectEqual(Span{ .start = 4, .end = 5 }, sub_first_tree.node(sub_first.superscript).?.span);

    var sup_first_result = try parseAlloc(std.testing.allocator, "x^3_2", .{});
    defer sup_first_result.deinit();
    const sup_first = try expectParsed(sup_first_result);
    const sup_first_tree = sup_first.tree();
    const sup_first_root = sup_first_tree.rowChildren(sup_first_tree.root()).?;
    const sup_first_node = sup_first_tree.node(sup_first_root[0]).?;
    const scripts = switch (sup_first_node.data) {
        .subsup => |value| value,
        else => return error.ExpectedCombinedScripts,
    };
    try expectData(.number, sup_first_tree.node(scripts.subscript).?);
    try expectData(.number, sup_first_tree.node(scripts.superscript).?);
}

test "parses grouped scripts and ignores spacing around markers" {
    var result = try parseAlloc(std.testing.allocator, "x % gap\n ^ {a+b}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const root_children = tree.rowChildren(tree.root()).?;
    const script_node = tree.node(root_children[0]).?;
    const script = switch (script_node.data) {
        .superscript => |value| value,
        else => return error.ExpectedSuperscript,
    };
    const group = tree.node(script.script).?;
    try expectData(.group, group);
    const body = switch (group.data) {
        .group => |value| value,
        else => unreachable,
    };
    try std.testing.expectEqual(@as(usize, 3), tree.rowChildren(body).?.len);
}

test "reports missing and duplicate scripts" {
    var missing_superscript = try parseAlloc(std.testing.allocator, "x^", .{});
    defer missing_superscript.deinit();
    try expectDiagnostic(missing_superscript, .missing_argument, .{ .start = 1, .end = 2 });

    var missing_subscript = try parseAlloc(std.testing.allocator, "x_ ^2", .{});
    defer missing_subscript.deinit();
    try expectDiagnostic(missing_subscript, .missing_argument, .{ .start = 1, .end = 2 });

    var duplicate_superscript = try parseAlloc(std.testing.allocator, "x^2^3", .{});
    defer duplicate_superscript.deinit();
    try expectDiagnostic(duplicate_superscript, .duplicate_script, .{ .start = 3, .end = 4 });

    var duplicate_subscript = try parseAlloc(std.testing.allocator, "x_2_3", .{});
    defer duplicate_subscript.deinit();
    try expectDiagnostic(duplicate_subscript, .duplicate_script, .{ .start = 3, .end = 4 });
}

test "parsed document keeps source and tree lifetimes together" {
    var input = [_]u8{ 'x', '+', '1' };
    var result = try parseAlloc(std.testing.allocator, &input, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);

    input[0] = 'y';
    try std.testing.expectEqualStrings("x+1", parsed.source());
    try std.testing.expectEqual(@as(usize, 4), parsed.tree().nodeCount());
}

test "ignores whitespace and comments while preserving row span" {
    const source = "  x % ignored\n + 1  ";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();

    try std.testing.expectEqual(@as(usize, 3), tree.rowChildren(tree.root()).?.len);
    try std.testing.expectEqual(Span{ .start = 0, .end = source.len }, tree.node(tree.root()).?.span);
}

test "reports structural and deferred syntax diagnostics" {
    var unexpected_close = try parseAlloc(std.testing.allocator, "x}", .{});
    defer unexpected_close.deinit();
    try expectDiagnostic(unexpected_close, .unexpected_token, .{ .start = 1, .end = 2 });

    var unclosed_group = try parseAlloc(std.testing.allocator, "x{y", .{});
    defer unclosed_group.deinit();
    try expectDiagnostic(unclosed_group, .unclosed_group, .{ .start = 1, .end = 2 });

    var unknown_command = try parseAlloc(std.testing.allocator, "\\unknown", .{});
    defer unknown_command.deinit();
    try expectDiagnostic(unknown_command, .unknown_command, .{ .start = 0, .end = 8 });

    var case_sensitive_command = try parseAlloc(std.testing.allocator, "\\Alpha", .{});
    defer case_sensitive_command.deinit();
    try expectDiagnostic(case_sensitive_command, .unknown_command, .{ .start = 0, .end = 6 });

    var trailing_escape = try parseAlloc(std.testing.allocator, "\\", .{});
    defer trailing_escape.deinit();
    try expectDiagnostic(trailing_escape, .unknown_command, .{ .start = 0, .end = 1 });

    var leading_script = try parseAlloc(std.testing.allocator, "^2", .{});
    defer leading_script.deinit();
    try expectDiagnostic(leading_script, .unexpected_token, .{ .start = 0, .end = 1 });
}

test "checks nesting and node limits" {
    var exact_depth = try parseAlloc(std.testing.allocator, "{x}", .{
        .max_nesting_depth = 1,
    });
    defer exact_depth.deinit();
    _ = try expectParsed(exact_depth);

    var excess_depth = try parseAlloc(std.testing.allocator, "{{x}}", .{
        .max_nesting_depth = 1,
    });
    defer excess_depth.deinit();
    try expectDiagnostic(excess_depth, .nesting_too_deep, .{ .start = 1, .end = 2 });

    var exact_optional_depth = try parseAlloc(std.testing.allocator, "\\sqrt[3]{x}", .{
        .max_nesting_depth = 1,
    });
    defer exact_optional_depth.deinit();
    _ = try expectParsed(exact_optional_depth);

    var excess_optional_depth = try parseAlloc(std.testing.allocator, "\\sqrt[3]{x}", .{
        .max_nesting_depth = 0,
    });
    defer excess_optional_depth.deinit();
    try expectDiagnostic(excess_optional_depth, .nesting_too_deep, .{ .start = 5, .end = 6 });

    var excess_fence_depth = try parseAlloc(std.testing.allocator, "\\left(x\\right)", .{
        .max_nesting_depth = 0,
    });
    defer excess_fence_depth.deinit();
    try expectDiagnostic(excess_fence_depth, .nesting_too_deep, .{ .start = 0, .end = 5 });

    var exact_nodes = try parseAlloc(std.testing.allocator, "x", .{ .max_nodes = 2 });
    defer exact_nodes.deinit();
    _ = try expectParsed(exact_nodes);

    var excess_nodes = try parseAlloc(std.testing.allocator, "x", .{ .max_nodes = 1 });
    defer excess_nodes.deinit();
    try expectDiagnostic(excess_nodes, .too_many_nodes, .{ .start = 0, .end = 1 });

    var exact_script_nodes = try parseAlloc(std.testing.allocator, "x^2", .{ .max_nodes = 4 });
    defer exact_script_nodes.deinit();
    _ = try expectParsed(exact_script_nodes);

    var excess_script_nodes = try parseAlloc(std.testing.allocator, "x^2", .{ .max_nodes = 3 });
    defer excess_script_nodes.deinit();
    try expectDiagnostic(excess_script_nodes, .too_many_nodes, .{ .start = 0, .end = 3 });

    var exact_fraction_nodes = try parseAlloc(std.testing.allocator, "\\frac{a}{b}", .{ .max_nodes = 8 });
    defer exact_fraction_nodes.deinit();
    _ = try expectParsed(exact_fraction_nodes);

    var excess_fraction_nodes = try parseAlloc(std.testing.allocator, "\\frac{a}{b}", .{ .max_nodes = 6 });
    defer excess_fraction_nodes.deinit();
    try expectDiagnostic(excess_fraction_nodes, .too_many_nodes, .{ .start = 0, .end = 11 });

    var exact_root_nodes = try parseAlloc(std.testing.allocator, "\\sqrt[3]{x}", .{ .max_nodes = 7 });
    defer exact_root_nodes.deinit();
    _ = try expectParsed(exact_root_nodes);

    var excess_root_nodes = try parseAlloc(std.testing.allocator, "\\sqrt[3]{x}", .{ .max_nodes = 5 });
    defer excess_root_nodes.deinit();
    try expectDiagnostic(excess_root_nodes, .too_many_nodes, .{ .start = 0, .end = 11 });
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var result = try parseAlloc(allocator, "\\left(\\overset{n}{\\sum} \\; \\text{area} = \\frac{\\sqrt[3]{\\alpha_{b+c}}}{\\beta_2}\\right) \\le \\pi", .{});
    defer result.deinit();
    _ = try expectParsed(result);
}

fn contentSpanSlice(source: []const u8, span: Span) []const u8 {
    return source[@intCast(span.start)..@intCast(span.end)];
}

test "parser cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

test "AMS profile parses bounded matrix rows and cells" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{matrix}a&b\\\\c&\\frac{d}{e}\\end{matrix}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = switch (result) {
        .document => |*value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    const tree = parsed.tree();
    const root_children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqual(@as(usize, 1), root_children.len);

    const table = switch (tree.node(root_children[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.matrix, table.kind);
    const rows = tree.children(table.rows).?;
    try std.testing.expectEqual(@as(usize, 2), rows.len);
    try std.testing.expectEqual(@as(usize, 2), tree.tableCells(rows[0]).?.len);
    try std.testing.expectEqual(@as(usize, 2), tree.tableCells(rows[1]).?.len);

    const second_cell = tree.tableCells(rows[1]).?[1];
    const second_cell_children = tree.rowChildren(second_cell).?;
    try std.testing.expectEqual(@as(usize, 1), second_cell_children.len);
    try expectData(.fraction, tree.node(second_cell_children[0]).?);
}

test "AMS profile parses smallmatrix as a compact undecorated table" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{smallmatrix}a&b\\\\c&d\\end{smallmatrix}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const table = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.small_matrix, table.kind);
    const rows = tree.children(table.rows).?;
    try std.testing.expectEqual(@as(usize, 2), rows.len);
    try std.testing.expectEqual(@as(usize, 2), tree.tableCells(rows[0]).?.len);
    try std.testing.expectEqual(@as(usize, 2), tree.tableCells(rows[1]).?.len);
}

test "AMS profile parses gathered as bounded one-column rows" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{gathered}x=1\\\\y=2\\end{gathered}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const table = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.gathered, table.kind);
    for (tree.children(table.rows).?) |row| {
        try std.testing.expectEqual(@as(usize, 1), tree.tableCells(row).?.len);
    }

    var aligned_cell = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{gathered}x&=1\\end{gathered}",
        .{},
        .ams,
    );
    defer aligned_cell.deinit();
    try expectDiagnostic(aligned_cell, .unexpected_token, .{ .start = 17, .end = 18 });
}

test "AMS profile parses multline as bounded one-column rows" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{multline}a+b\\\\c+d\\\\e+f\\end{multline}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const table = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.multline, table.kind);
    try std.testing.expectEqual(@as(usize, 3), tree.children(table.rows).?.len);
    for (tree.children(table.rows).?) |row| {
        try std.testing.expectEqual(@as(usize, 1), tree.tableCells(row).?.len);
    }

    var aligned_cell = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{multline}a&b\\end{multline}",
        .{},
        .ams,
    );
    defer aligned_cell.deinit();
    try expectDiagnostic(aligned_cell, .unexpected_token, .{ .start = 17, .end = 18 });
}

test "AMS profile parses split as bounded two-column rows" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{split}f(x)&=x^2\\\\&=(x+1)^2\\end{split}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const table = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.split, table.kind);
    try std.testing.expectEqual(@as(usize, 2), tree.children(table.rows).?.len);
    for (tree.children(table.rows).?) |row| {
        try std.testing.expectEqual(@as(usize, 2), tree.tableCells(row).?.len);
    }

    for ([_][]const u8{
        "\\begin{split}x=1\\end{split}",
        "\\begin{split}x&=&1\\end{split}",
    }) |source| {
        var invalid = try parseAllocWithProfile(std.testing.allocator, source, .{}, .ams);
        defer invalid.deinit();
        try std.testing.expect(switch (invalid) {
            .diagnostic => |failure| failure.code == .unexpected_token,
            .document => false,
        });
    }
}

test "AMS profile validates alignedat pair counts" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{alignedat}{2}a&=b&c&=d\\\\x&=y&z&=w\\end{alignedat}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const table = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.aligned_at, table.kind);
    for (tree.children(table.rows).?) |row| {
        try std.testing.expectEqual(@as(usize, 4), tree.tableCells(row).?.len);
    }

    const invalid_cases = [_][]const u8{
        "\\begin{alignedat}{0}x&=1\\end{alignedat}",
        "\\begin{alignedat}{2}x&=1\\end{alignedat}",
        "\\begin{alignedat}x&=1\\end{alignedat}",
    };
    for (invalid_cases) |source| {
        var invalid = try parseAllocWithProfile(std.testing.allocator, source, .{}, .ams);
        defer invalid.deinit();
        try std.testing.expect(switch (invalid) {
            .diagnostic => true,
            .document => false,
        });
    }

    var bounded = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{alignedat}{2}a&=b&c&=d\\end{alignedat}",
        .{ .max_matrix_columns = 3 },
        .ams,
    );
    defer bounded.deinit();
    try std.testing.expectEqual(
        DiagnosticCode.too_many_matrix_columns,
        switch (bounded) {
            .diagnostic => |failure| failure.code,
            .document => return error.ExpectedDiagnostic,
        },
    );
}

test "AMS profile parses bounded array column specifications" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{array}{lcr}a&b&c\\\\d&e&f\\end{array}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const array = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .array => |value| value,
        else => return error.ExpectedArray,
    };
    const columns = tree.children(array.columns).?;
    try std.testing.expectEqual(@as(usize, 3), columns.len);
    try std.testing.expectEqual(ast.ColumnAlignment.left, switch (tree.node(columns[0]).?.data) {
        .column_alignment => |value| value,
        else => return error.ExpectedColumnAlignment,
    });
    try std.testing.expectEqual(ast.ColumnAlignment.center, switch (tree.node(columns[1]).?.data) {
        .column_alignment => |value| value,
        else => return error.ExpectedColumnAlignment,
    });
    try std.testing.expectEqual(ast.ColumnAlignment.right, switch (tree.node(columns[2]).?.data) {
        .column_alignment => |value| value,
        else => return error.ExpectedColumnAlignment,
    });
    const table = switch (tree.node(array.table).?.data) {
        .table => |value| value,
        else => return error.ExpectedTable,
    };
    try std.testing.expectEqual(ast.TableKind.array, table.kind);
    for (tree.children(table.rows).?) |row| {
        try std.testing.expectEqual(@as(usize, 3), tree.tableCells(row).?.len);
    }

    const invalid_cases = [_][]const u8{
        "\\begin{array}x\\end{array}",
        "\\begin{array}{}x\\end{array}",
        "\\begin{array}{lx}a&b\\end{array}",
        "\\begin{array}{lc}a\\end{array}",
    };
    for (invalid_cases) |source| {
        var invalid = try parseAllocWithProfile(std.testing.allocator, source, .{}, .ams);
        defer invalid.deinit();
        try std.testing.expect(switch (invalid) {
            .diagnostic => true,
            .document => false,
        });
    }

    var bounded = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{array}{lc}a&b\\end{array}",
        .{ .max_matrix_columns = 1 },
        .ams,
    );
    defer bounded.deinit();
    try std.testing.expectEqual(
        DiagnosticCode.too_many_matrix_columns,
        switch (bounded) {
            .diagnostic => |failure| failure.code,
            .document => return error.ExpectedDiagnostic,
        },
    );
}

test "AMS array columns accept only bounded interior vertical separators" {
    var result = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{array}{l|cr}a&b&c\\end{array}",
        .{},
        .ams,
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();
    const array = switch (tree.node(tree.rowChildren(tree.root()).?[0]).?.data) {
        .array => |value| value,
        else => return error.ExpectedArray,
    };
    const columns = tree.children(array.columns).?;
    try std.testing.expectEqual(@as(usize, 3), columns.len);
    try std.testing.expectEqual(
        ast.ColumnAlignment.left_with_separator,
        switch (tree.node(columns[0]).?.data) {
            .column_alignment => |value| value,
            else => return error.ExpectedColumnAlignment,
        },
    );

    const invalid_cases = [_][]const u8{
        "\\begin{array}{|lr}a&b\\end{array}",
        "\\begin{array}{l||r}a&b\\end{array}",
        "\\begin{array}{lr|}a&b\\end{array}",
    };
    for (invalid_cases) |source| {
        var invalid = try parseAllocWithProfile(std.testing.allocator, source, .{}, .ams);
        defer invalid.deinit();
        try std.testing.expect(switch (invalid) {
            .diagnostic => |failure| failure.code == .unexpected_token,
            .document => false,
        });
    }
}

test "matrix syntax is profile gated and reports environment failures" {
    var core = try parseAlloc(std.testing.allocator, "\\begin{matrix}x\\end{matrix}", .{});
    defer core.deinit();
    try expectDiagnostic(core, .unknown_command, .{ .start = 0, .end = 6 });

    var unknown = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{unknown}x\\end{unknown}",
        .{},
        .ams,
    );
    defer unknown.deinit();
    try expectDiagnostic(unknown, .unknown_environment, .{ .start = 7, .end = 14 });

    var mismatched = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{matrix}x\\end{unknown}",
        .{},
        .ams,
    );
    defer mismatched.deinit();
    try expectDiagnostic(mismatched, .mismatched_environment, .{ .start = 20, .end = 27 });

    var unclosed = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{matrix}x",
        .{},
        .ams,
    );
    defer unclosed.deinit();
    try expectDiagnostic(unclosed, .unclosed_environment, .{ .start = 0, .end = 6 });
}

test "matrix parser enforces independent row and column limits" {
    var rows = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{matrix}a\\\\b\\end{matrix}",
        .{ .max_matrix_rows = 1 },
        .ams,
    );
    defer rows.deinit();
    try std.testing.expectEqual(
        DiagnosticCode.too_many_matrix_rows,
        switch (rows) {
            .diagnostic => |failure| failure.code,
            .document => return error.ExpectedDiagnostic,
        },
    );

    var columns = try parseAllocWithProfile(
        std.testing.allocator,
        "\\begin{matrix}a&b\\end{matrix}",
        .{ .max_matrix_columns = 1 },
        .ams,
    );
    defer columns.deinit();
    try std.testing.expectEqual(
        DiagnosticCode.too_many_matrix_columns,
        switch (columns) {
            .diagnostic => |failure| failure.code,
            .document => return error.ExpectedDiagnostic,
        },
    );
}
