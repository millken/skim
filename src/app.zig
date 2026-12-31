//! Application lifecycle, repeating timers, and screen queries.

const std = @import("std");
const types = @import("types.zig");
const platform = @import("platform/platform.zig");

pub const App = struct {
    pub fn init(opts: types.AppOptions) void {
        platform.backend.appInit(opts.accessory);
    }

    pub fn run() void {
        platform.backend.appRun();
    }

    pub fn quit() void {
        platform.backend.appQuit();
    }

    pub fn dpiScale() f32 {
        return platform.backend.appDpiScale();
    }

    pub fn uiScale() f32 {
        return platform.backend.appUiScale();
    }

    pub fn preferredLanguage() [:0]const u8 {
        return platform.backend.appPreferredLanguage();
    }

    pub fn isDarkMode() bool {
        return platform.backend.appIsDarkMode();
    }

    pub fn dispatchMain(ctx_ptr: anytype, comptime cb: fn (@TypeOf(ctx_ptr)) void) void {
        const Ptr = @TypeOf(ctx_ptr);
        comptime assertSinglePointer(Ptr);
        const Wrapper = struct {
            fn invoke(raw: ?*anyopaque) callconv(.c) void {
                const typed: Ptr = @ptrCast(@alignCast(raw.?));
                cb(typed);
            }
        };
        platform.backend.dispatchMain(Wrapper.invoke, @ptrCast(@constCast(ctx_ptr)));
    }
};

pub const Timer = struct {
    handle: platform.backend.OsTimer,

    pub fn start(interval_ms: u32, ctx_ptr: anytype, comptime cb: fn (@TypeOf(ctx_ptr)) void) Timer {
        const Ptr = @TypeOf(ctx_ptr);
        comptime assertSinglePointer(Ptr);
        const Wrapper = struct {
            fn invoke(raw: ?*anyopaque) callconv(.c) void {
                const typed: Ptr = @ptrCast(@alignCast(raw.?));
                cb(typed);
            }
        };
        return .{ .handle = platform.backend.timerStart(interval_ms, Wrapper.invoke, @ptrCast(@constCast(ctx_ptr))) };
    }

    pub fn stop(self: Timer) void {
        platform.backend.timerStop(self.handle);
    }
};

pub const Screen = struct {
    pub fn count() u32 {
        return platform.backend.screenCount();
    }

    pub fn list(gpa: std.mem.Allocator) ![]types.ScreenInfo {
        const n = platform.backend.screenCount();
        if (n == 0) return &.{};
        const out = try gpa.alloc(types.ScreenInfo, n);
        errdefer gpa.free(out);
        const written = platform.backend.screenList(out.ptr, n);
        if (written == 0) {
            gpa.free(out);
            return &.{};
        }
        if (written < n) return try gpa.realloc(out, written);
        return out;
    }
};

fn assertSinglePointer(comptime T: type) void {
    const info = @typeInfo(T);
    if (info != .pointer or info.pointer.size != .one) {
        @compileError("expected a single-item pointer (*T or *const T)");
    }
}
