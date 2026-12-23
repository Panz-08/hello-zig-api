const std = @import("std");

const default_port: u16 = 8080;
const json_headers = [_]std.http.Header{
    .{ .name = "content-type", .value = "application/json; charset=utf-8" },
};
const method_not_allowed_headers = [_]std.http.Header{
    .{ .name = "content-type", .value = "application/json; charset=utf-8" },
    .{ .name = "allow", .value = "GET, HEAD" },
};
const max_name_len = 96;

pub fn main() !void {
    var debug_allocator: std.heap.DebugAllocator(.{}) = .init;
    defer _ = debug_allocator.deinit();
    const gpa = debug_allocator.allocator();

    var threaded: std.Io.Threaded = .init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    const port = default_port;

    const address = try std.Io.net.IpAddress.parse("0.0.0.0", port);
    var server = try address.listen(io, .{ .reuse_address = true });
    defer server.deinit(io);

    std.log.info("hello-zig-api listening on http://0.0.0.0:{d}", .{port});

    while (true) {
        const stream = server.accept(io) catch |err| {
            std.log.err("accept failed: {t}", .{err});
            continue;
        };
        handleConnection(io, stream) catch |err| {
            std.log.err("connection failed: {t}", .{err});
        };
    }
}

fn handleConnection(io: std.Io, stream: std.Io.net.Stream) !void {
    defer stream.close(io);

    var recv_buffer: [4096]u8 = undefined;
    var send_buffer: [4096]u8 = undefined;

    var stream_reader = stream.reader(io, &recv_buffer);
    var stream_writer = stream.writer(io, &send_buffer);

    var server = std.http.Server.init(&stream_reader.interface, &stream_writer.interface);

    while (true) {
        var request = server.receiveHead() catch |err| switch (err) {
            error.HttpConnectionClosing,
            error.HttpRequestTruncated,
            error.HttpHeadersInvalid,
            error.HttpHeadersOversize,
            => return,
            else => return err,
        };

        try route(&request);

        if (!request.head.keep_alive) return;
    }
}

const Response = struct {
    status: std.http.Status,
    body: []const u8,
};

fn route(request: *std.http.Server.Request) !void {
    var body_buffer: [1024]u8 = undefined;
    const response = responseFor(request.head.method, request.head.target, &body_buffer);
    const headers: []const std.http.Header = switch (response.status) {
        .method_not_allowed => &method_not_allowed_headers,
        else => &json_headers,
    };
    try request.respond(response.body, .{
        .status = response.status,
        .extra_headers = headers,
    });
}

/// Return the path portion of a request target, dropping any query string.
fn pathOf(target: []const u8) []const u8 {
    const end = std.mem.indexOfScalar(u8, target, '?') orelse target.len;
    return target[0..end];
}

/// Find the first value of `key` in the query string of `target`.
fn queryParam(target: []const u8, key: []const u8) ?[]const u8 {
    const query_start = std.mem.indexOfScalar(u8, target, '?') orelse return null;
    var query = target[query_start + 1 ..];
    if (std.mem.indexOfScalar(u8, query, '#')) |fragment| {
        query = query[0..fragment];
    }

    var pairs = std.mem.splitScalar(u8, query, '&');
    while (pairs.next()) |pair| {
        const equals = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (std.mem.eql(u8, pair[0..equals], key)) return pair[equals + 1 ..];
    }
    return null;
}

fn hexValue(byte: u8) ?u8 {
    return switch (byte) {
        '0'...'9' => byte - '0',
        'a'...'f' => byte - 'a' + 10,
        'A'...'F' => byte - 'A' + 10,
        else => null,
    };
}

/// Decode %XX escapes and '+' into `out`. Invalid escapes or too-long input
/// return null so the caller can answer with 400.
fn percentDecode(input: []const u8, out: []u8) ?[]const u8 {
    var written: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        if (written >= out.len) return null;

        if (input[i] == '%') {
            if (i + 2 >= input.len) return null;
            const high = hexValue(input[i + 1]) orelse return null;
            const low = hexValue(input[i + 2]) orelse return null;
            out[written] = high * 16 + low;
            i += 3;
        } else if (input[i] == '+') {
            out[written] = ' ';
            i += 1;
        } else {
            out[written] = input[i];
            i += 1;
        }
        written += 1;
    }
    return out[0..written];
}

/// Escape a string for inclusion inside a JSON string literal.
fn escapeJson(input: []const u8, out: []u8) ?[]const u8 {
    var written: usize = 0;
    for (input) |byte| {
        const escaped: []const u8 = switch (byte) {
            '"' => "\\\"",
            '\\' => "\\\\",
            '\n' => "\\n",
            '\r' => "\\r",
            '\t' => "\\t",
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f => {
                if (written + 6 > out.len) return null;
                const hex = "0123456789abcdef";
                out[written] = '\\';
                out[written + 1] = 'u';
                out[written + 2] = '0';
                out[written + 3] = '0';
                out[written + 4] = hex[byte >> 4];
                out[written + 5] = hex[byte & 0x0f];
                written += 6;
                continue;
            },
            else => &[_]u8{byte},
        };

        if (written + escaped.len > out.len) return null;
        @memcpy(out[written..][0..escaped.len], escaped);
        written += escaped.len;
    }
    return out[0..written];
}

fn helloResponse(target: []const u8, buffer: []u8) Response {
    const default_body = "{\"message\":\"hello zig\"}";

    const raw_name = queryParam(target, "name") orelse {
        return .{ .status = .ok, .body = default_body };
    };

    var decoded_buffer: [max_name_len]u8 = undefined;
    const decoded = percentDecode(raw_name, &decoded_buffer) orelse {
        return .{ .status = .bad_request, .body = "{\"error\":\"invalid name encoding\"}" };
    };
    const name = std.mem.trim(u8, decoded, " \t");
    if (name.len == 0) {
        return .{ .status = .ok, .body = default_body };
    }

    var escaped_buffer: [max_name_len * 6]u8 = undefined;
    const escaped = escapeJson(name, &escaped_buffer) orelse {
        return .{ .status = .bad_request, .body = "{\"error\":\"name too long\"}" };
    };

    const body = std.fmt.bufPrint(buffer, "{{\"message\":\"hello {s}\"}}", .{escaped}) catch {
        return .{ .status = .internal_server_error, .body = "{\"error\":\"internal error\"}" };
    };
    return .{ .status = .ok, .body = body };
}

fn isReadMethod(method: std.http.Method) bool {
    return method == .GET or method == .HEAD;
}

fn responseFor(method: std.http.Method, target: []const u8, buffer: []u8) Response {
    const path = pathOf(target);
    const isHello = std.mem.eql(u8, path, "/") or std.mem.eql(u8, path, "/hello");
    const isHealth = std.mem.eql(u8, path, "/health");

    if (!isHello and !isHealth) {
        return .{ .status = .not_found, .body = "{\"error\":\"not found\"}" };
    }

    if (!isReadMethod(method)) {
        return .{ .status = .method_not_allowed, .body = "{\"error\":\"method not allowed\"}" };
    }

    if (isHealth) {
        return .{ .status = .ok, .body = "{\"status\":\"ok\"}" };
    }

    return helloResponse(target, buffer);
}

test "responseFor serves hello zig" {
    var buffer: [1024]u8 = undefined;
    const root = responseFor(.GET, "/", &buffer);
    try std.testing.expectEqual(std.http.Status.ok, root.status);
    try std.testing.expectEqualStrings("{\"message\":\"hello zig\"}", root.body);

    const hello = responseFor(.GET, "/hello", &buffer);
    try std.testing.expectEqualStrings(root.body, hello.body);

    const head = responseFor(.HEAD, "/hello", &buffer);
    try std.testing.expectEqualStrings(root.body, head.body);

    try std.testing.expectEqual(std.http.Status.ok, responseFor(.GET, "/health", &buffer).status);
    try std.testing.expectEqual(std.http.Status.not_found, responseFor(.GET, "/nope", &buffer).status);
}

test "query strings are ignored for routing" {
    var buffer: [1024]u8 = undefined;
    const health = responseFor(.GET, "/health?verbose=1", &buffer);
    try std.testing.expectEqual(std.http.Status.ok, health.status);
    try std.testing.expectEqualStrings("{\"status\":\"ok\"}", health.body);

    const unknown = responseFor(.GET, "/nope?x=1", &buffer);
    try std.testing.expectEqual(std.http.Status.not_found, unknown.status);
}

test "name query parameter is decoded and escaped" {
    var buffer: [1024]u8 = undefined;

    const plain = responseFor(.GET, "/hello?name=Alpanza", &buffer);
    try std.testing.expectEqualStrings("{\"message\":\"hello Alpanza\"}", plain.body);

    const encoded = responseFor(.GET, "/?name=Alpanza%20Pratama+08", &buffer);
    try std.testing.expectEqualStrings("{\"message\":\"hello Alpanza Pratama 08\"}", encoded.body);

    const quoted = responseFor(.GET, "/hello?name=a%22b%5Cc", &buffer);
    try std.testing.expectEqualStrings("{\"message\":\"hello a\\\"b\\\\c\"}", quoted.body);

    const empty = responseFor(.GET, "/hello?name=%20", &buffer);
    try std.testing.expectEqualStrings("{\"message\":\"hello zig\"}", empty.body);
}

test "invalid name encodings return 400" {
    var buffer: [1024]u8 = undefined;

    const bad_escape = responseFor(.GET, "/hello?name=%ZZ", &buffer);
    try std.testing.expectEqual(std.http.Status.bad_request, bad_escape.status);

    const truncated = responseFor(.GET, "/hello?name=%2", &buffer);
    try std.testing.expectEqual(std.http.Status.bad_request, truncated.status);
}

test "non-read methods return 405 with allow header" {
    var buffer: [1024]u8 = undefined;

    const post = responseFor(.POST, "/hello", &buffer);
    try std.testing.expectEqual(std.http.Status.method_not_allowed, post.status);
    try std.testing.expectEqualStrings("{\"error\":\"method not allowed\"}", post.body);

    const deleted = responseFor(.DELETE, "/health", &buffer);
    try std.testing.expectEqual(std.http.Status.method_not_allowed, deleted.status);

    // Unknown paths still report 404 regardless of method.
    const post_unknown = responseFor(.POST, "/nope", &buffer);
    try std.testing.expectEqual(std.http.Status.not_found, post_unknown.status);
}
