//! Native host boundary. Provider behavior stays in the existing Zig modules.
const std = @import("std");
const x = @import("x.zig");
const ig = @import("instagram.zig");
const job = @import("job.zig");
const Config = @import("config.zig").Config;
const cap = 32 * 1024 * 1024;
var guest_cache: x.GuestTokenCache = .{};
const Stage = enum { guest, graphql, syndication, instagram_page, instagram_query, done, failed };
const Header = struct { name: []const u8, value: []const u8 };
const Request = struct { url: []const u8, method: []const u8 = "GET", headers: []const Header = &.{}, body: ?[]const u8 = null, maximum: usize, provider: []const u8 };
const Item = struct { id: []const u8, ordinal: u32, kind: []const u8, url: ?[]const u8, width: ?u32, height: ?u32 };
const Plan = struct { provider: []const u8, title: []const u8, requires_selection: bool, items: []const Item };
const Session = struct {
    backing: []u8,
    memory: std.heap.FixedBufferAllocator,
    stage: Stage = .failed,
    code: []const u8 = "InvalidUrl",
    id: []const u8 = "",
    page_url: []const u8 = "",
    guest: []const u8 = "",
    csrf: []const u8 = "",
    lsd: []const u8 = "",
    retries: u8 = 0,
    redirects: u8 = 0,
    shared_link: bool = false,
    hint: ?u8 = null,
    probe: ?job.Probe = null,
    view: ?[]const u8 = null,
    fn allocator(s: *Session) std.mem.Allocator {
        return s.memory.allocator();
    }
    fn fail(s: *Session, err: anyerror) void {
        s.stage = .failed;
        s.code = @errorName(err);
    }
    fn fallback(s: *Session, err: anyerror) void {
        if (x.Protocol.terminalError(err)) return s.fail(err);
        s.code = @errorName(err);
        s.stage = .syndication;
    }
    fn request(s: *Session) !Request {
        const a = s.allocator();
        const config = Config{};
        return switch (s.stage) {
            .guest => .{ .url = config.x_guest_endpoint, .method = "POST", .maximum = 64 * 1024, .provider = "x", .headers = &.{ .{ .name = "Authorization", .value = x.Protocol.bearer }, .{ .name = "User-Agent", .value = x.Protocol.agent } } },
            .graphql => blk: {
                const h = try a.alloc(Header, 5);
                h[0] = .{ .name = "Authorization", .value = x.Protocol.bearer };
                h[1] = .{ .name = "x-guest-token", .value = s.guest };
                h[2] = .{ .name = "x-twitter-active-user", .value = "yes" };
                h[3] = .{ .name = "x-twitter-client-language", .value = "en" };
                h[4] = .{ .name = "User-Agent", .value = x.Protocol.agent };
                break :blk .{ .url = try x.Protocol.graphqlRequestUrl(a, config.x_graphql_endpoint, s.id), .maximum = 2 * 1024 * 1024, .headers = h, .provider = "x" };
            },
            .syndication => .{ .url = try std.fmt.allocPrint(a, "{s}?id={s}&token={s}&lang=en", .{ config.x_syndication_endpoint, s.id, try x.Protocol.encode(a, try x.Protocol.token(a, s.id)) }), .maximum = 512 * 1024, .provider = "x" },
            .instagram_page => .{ .url = s.page_url, .maximum = 4 * 1024 * 1024, .headers = &.{.{ .name = "User-Agent", .value = ig.Protocol.user_agent }}, .provider = "instagram" },
            .instagram_query => blk: {
                const variables = try std.fmt.allocPrint(a, "{{\"shortcode\":\"{s}\",\"__relay_internal__pv__PolarisAIGMMediaWebLabelEnabledrelayprovider\":false}}", .{s.id});
                const body = try std.fmt.allocPrint(a, "doc_id={s}&server_timestamps=true&variables={s}&lsd={s}", .{ ig.Protocol.query_id, try ig.Protocol.encode(a, variables), try ig.Protocol.encode(a, s.lsd) });
                const h = try a.alloc(Header, 8);
                h[0] = .{ .name = "Content-Type", .value = "application/x-www-form-urlencoded" };
                h[1] = .{ .name = "x-ig-app-id", .value = ig.Protocol.app_id };
                h[2] = .{ .name = "x-csrftoken", .value = s.csrf };
                h[3] = .{ .name = "x-fb-lsd", .value = s.lsd };
                h[4] = .{ .name = "Referer", .value = s.page_url };
                h[5] = .{ .name = "Origin", .value = "https://www.instagram.com" };
                h[6] = .{ .name = "Cookie", .value = try std.fmt.allocPrint(a, "csrftoken={s}", .{s.csrf}) };
                h[7] = .{ .name = "User-Agent", .value = ig.Protocol.user_agent };
                break :blk .{ .url = "https://www.instagram.com/graphql/query", .method = "POST", .body = body, .headers = h, .maximum = 4 * 1024 * 1024, .provider = "instagram" };
            },
            else => error.InvalidState,
        };
    }
    fn accept(s: *Session, status: u16, bytes: []const u8, location: []const u8, csrf: []const u8) !void {
        if (s.stage == .done or s.stage == .failed) return error.InvalidState;
        const a = s.allocator();
        const req = try s.request();
        if (bytes.len > req.maximum) return error.MetadataTooLarge;
        if (status == 0) {
            if (s.stage == .guest or s.stage == .graphql) return s.fallback(error.XMetadataTransportFailed);
            return error.NetworkUnavailable;
        }
        if (s.stage == .guest) {
            if (status != 200) return s.fallback(if (status == 429) error.XRateLimited else error.XMetadataRejected);
            const parsed = std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{}) catch return s.fallback(error.XMetadataMalformed);
            if (parsed != .object) return s.fallback(error.XMetadataMalformed);
            const value = parsed.object.get("guest_token") orelse return s.fallback(error.XMetadataMalformed);
            if (value != .string or value.string.len == 0 or value.string.len > 128 or std.mem.indexOfAny(u8, value.string, "\r\n\x00") != null) return s.fallback(error.XMetadataMalformed);
            s.guest = value.string;
            _ = guest_cache.storeIfEmpty(s.guest);
            s.stage = .graphql;
            return;
        }
        if (s.stage == .graphql or s.stage == .syndication) {
            if (s.stage == .graphql and (status == 401 or status == 403 or status == 429) and s.retries == 0) {
                s.retries += 1;
                _ = guest_cache.invalidateIfEqual(s.guest);
                s.stage = .guest;
                return;
            }
            const result = blk: {
                if (status != 200) break :blk @as(anyerror!job.Probe, if (status == 429) error.XRateLimited else error.XMetadataRejected);
                break :blk if (s.stage == .graphql) x.Protocol.graphql(a, &Config{}, s.id, bytes, 1) else x.Protocol.syndication(a, &Config{}, s.id, bytes, 1);
            } catch |err| {
                if (s.stage == .graphql) return s.fallback(err);
                return err;
            };
            s.probe = result;
            s.stage = .done;
            return;
        }
        if (status >= 300 and status < 400 and location.len > 0) {
            if (s.stage != .instagram_page or s.redirects >= 3) return error.InstagramTooManyRedirects;
            const next = try ig.Protocol.redirect(a, &Config{}, s.page_url, location, true);
            try ig.Protocol.accessRedirect(next);
            s.page_url = next;
            s.redirects += 1;
            return;
        }
        try ig.Protocol.status(status);
        if (s.stage == .instagram_page and s.shared_link) {
            const parsed = try ig.parseUrl(s.page_url);
            if (parsed.shared_link) return error.InstagramUnsupported;
            s.id = try a.dupe(u8, parsed.shortcode);
            s.hint = parsed.highlighted_ordinal;
        }
        if (try ig.Protocol.page(a, &Config{}, s.id, bytes, 1, s.hint)) |probe| {
            s.probe = probe;
            s.stage = .done;
            return;
        }
        if (std.mem.indexOf(u8, bytes, "challenge_required") != null) return error.InstagramChallengeRequired;
        if (std.mem.indexOf(u8, bytes, "login_required") != null) return error.InstagramLoginRequired;
        if (s.stage == .instagram_query) return error.InstagramMetadataIncomplete;
        const csrf_value = if (csrf.len > 0) csrf else ig.Protocol.token(bytes, "\"csrf_token\":\"") orelse "";
        if (csrf_value.len > 256 or std.mem.indexOfAny(u8, csrf_value, "\r\n\x00;") != null) return error.InvalidMetadata;
        s.csrf = try a.dupe(u8, csrf_value);
        s.lsd = try a.dupe(u8, ig.Protocol.token(bytes, "[\"LSD\",[],{\"token\":\"") orelse "");
        s.stage = .instagram_query;
    }
    fn plan(s: *Session) !Plan {
        const probe = s.probe orelse return error.InvalidState;
        const items = try s.allocator().alloc(Item, probe.item_count);
        if (probe.x_plan) |p| {
            for (p.items, 0..) |item, i| {
                const variant = if (item.video_variants.len > 0) item.video_variants[0] else null;
                items[i] = .{ .id = item.id, .ordinal = item.ordinal, .kind = if (item.kind == .photo) "image" else "video", .url = if (variant) |v| v.url else item.photo_url, .width = if (variant) |v| v.width else item.width, .height = if (variant) |v| v.height else item.height };
            }
        } else if (probe.instagram_plan) |p| {
            for (p.items, 0..) |item, i| items[i] = .{ .id = item.id, .ordinal = item.ordinal, .kind = @tagName(item.kind), .url = item.url, .width = item.width, .height = item.height };
        }
        return .{ .provider = if (probe.x_plan != null) "x" else "instagram", .title = probe.title, .requires_selection = probe.instagram_plan != null and items.len > 1, .items = items };
    }
    fn json(s: *Session) ![]const u8 {
        if (s.view) |view| return view;
        const value = switch (s.stage) {
            .failed => try std.json.Stringify.valueAlloc(s.allocator(), .{ .kind = "error", .code = s.code }, .{}),
            .done => try std.json.Stringify.valueAlloc(s.allocator(), .{ .kind = "result", .plan = try s.plan() }, .{}),
            else => try std.json.Stringify.valueAlloc(s.allocator(), .{ .kind = "request", .request = try s.request() }, .{}),
        };
        s.view = value;
        return value;
    }
};

export fn xvid_create(bytes: [*]const u8, len: usize) ?*Session {
    if (len == 0 or len > 4096) return null;
    const s = std.heap.page_allocator.create(Session) catch return null;
    const backing = std.heap.page_allocator.alloc(u8, cap) catch {
        std.heap.page_allocator.destroy(s);
        return null;
    };
    s.* = .{ .backing = backing, .memory = .init(backing) };
    const raw = s.allocator().dupe(u8, bytes[0..len]) catch unreachable;
    if (x.parseStatusUrl(raw)) |parsed| {
        s.id = parsed.status_id;
        s.stage = .guest;
        if (guest_cache.get()) |cached| {
            s.guest = s.allocator().dupe(u8, cached.bytes[0..cached.length]) catch unreachable;
            s.stage = .graphql;
        }
    } else |_| {
        const parsed = ig.parseUrl(raw) catch return s;
        s.stage = .instagram_page;
        s.id = parsed.shortcode;
        s.hint = parsed.highlighted_ordinal;
        s.shared_link = parsed.shared_link;
        s.page_url = std.fmt.allocPrint(s.allocator(), "https://www.instagram.com/{s}/{s}/", .{ parsed.route, parsed.shortcode }) catch unreachable;
    }
    return s;
}
const View = extern struct { ptr: [*]const u8, len: usize };
export fn xvid_step(s: *Session) View {
    const text = s.json() catch "{\"kind\":\"error\",\"code\":\"OutOfMemory\"}";
    return .{ .ptr = text.ptr, .len = text.len };
}
export fn xvid_receive(s: *Session, status: u16, body: [*]const u8, length: usize, location: [*]const u8, location_len: usize, csrf: [*]const u8, csrf_len: usize) void {
    s.view = null;
    if (length > 4 * 1024 * 1024 or location_len > 4096 or csrf_len > 256) {
        s.fail(error.MetadataTooLarge);
        return;
    }
    const owned = s.allocator().dupe(u8, body[0..length]) catch {
        s.fail(error.OutOfMemory);
        return;
    };
    s.accept(status, owned, location[0..location_len], csrf[0..csrf_len]) catch |err| s.fail(err);
}
export fn xvid_destroy(s: *Session) void {
    std.heap.page_allocator.free(s.backing);
    std.heap.page_allocator.destroy(s);
}
export fn xvid_media_allowed(bytes: [*]const u8, len: usize, provider: u8, video: bool) bool {
    if (len == 0 or len > 4096) return false;
    return if (provider == 0) x.Protocol.mediaAllowed(bytes[0..len], video) else ig.allowedUrl(&Config{}, bytes[0..len], false);
}
