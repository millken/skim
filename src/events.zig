//! Input event types for skim.

const types = @import("types.zig");

pub const MouseButton = enum(u8) {
    left = 0,
    right = 1,
    middle = 2,
    none = 3,
};

pub const EvMouse = struct {
    button: MouseButton,
    x: f32,
    y: f32,
    lx: f32 = 0,
    ly: f32 = 0,
    modifiers: types.Modifiers = .{},
    clicks: u16 = 1,
};

pub const EvKey = struct {
    key: types.Key,
    modifiers: types.Modifiers = .{},
    text: [4]u8 = @splat(0),
    text_len: u8 = 0,

    pub fn utf8(self: *const EvKey) []const u8 {
        return self.text[0..@min(self.text_len, 4)];
    }
};

pub const EvScroll = struct {
    dx: f32,
    dy: f32,
};
