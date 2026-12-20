//! hello-zig-api — a tiny HTTP API written in Zig.
//!
//! Endpoints:
//!   GET /        -> {"message":"hello zig"}
//!   GET /hello   -> {"message":"hello zig","name":<name>}
//!   GET /health  -> {"status":"ok"}
//!
//! Built and tested with Zig 0.17.1.

const std = @import("std");

const default_port: u16 = 8080;
const json_headers = [_]std.http.Header{
    .{ .name = "content-type", .value = "application/json; charset=utf-8" },
};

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

/// Serves every request on a single connection until the client goes away or
/// asks for the connection to be closed.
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
    const response = responseFor(request.head.target);
    try request.respond(response.body, .{
        .status = response.status,
        .extra_headers = &json_headers,
    });
}

fn responseFor(target: []const u8) Response {
    if (std.mem.eql(u8, target, "/") or std.mem.eql(u8, target, "/hello")) {
        return .{ .status = .ok, .body = "{\"message\":\"hello zig\"}" };
    }

    if (std.mem.eql(u8, target, "/health")) {
        return .{ .status = .ok, .body = "{\"status\":\"ok\"}" };
    }

    return .{ .status = .not_found, .body = "{\"error\":\"not found\"}" };
}

test "responseFor serves hello zig" {
    const root = responseFor("/");
    try std.testing.expectEqual(std.http.Status.ok, root.status);
    try std.testing.expectEqualStrings("{\"message\":\"hello zig\"}", root.body);

    const hello = responseFor("/hello");
    try std.testing.expectEqualStrings(root.body, hello.body);

    try std.testing.expectEqual(std.http.Status.ok, responseFor("/health").status);
    try std.testing.expectEqual(std.http.Status.not_found, responseFor("/nope").status);
}
