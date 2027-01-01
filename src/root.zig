//! skim — minimal cross-platform self-drawn UI framework.

const std = @import("std");
const types = @import("types.zig");
const events = @import("events.zig");
const app_mod = @import("app.zig");
const draw_mod = @import("draw.zig");
const image_mod = @import("image.zig");
const surface_mod = @import("surface.zig");
const window_mod = @import("window.zig");
const platform = @import("platform/platform.zig");

// Core types
pub const Point = types.Point;
pub const Size = types.Size;
pub const Rect = types.Rect;
pub const Color = types.Color;
pub const WindowFlags = types.WindowFlags;
pub const CursorShape = types.CursorShape;
pub const Align = types.Align;
pub const LineCap = types.LineCap;
pub const LineJoin = types.LineJoin;
pub const ImageFilter = types.ImageFilter;
pub const FontStyle = types.FontStyle;
pub const Key = types.Key;
pub const Modifiers = types.Modifiers;
pub const ScreenInfo = types.ScreenInfo;
pub const TextMetrics = types.TextMetrics;
pub const PlatformCapabilities = types.PlatformCapabilities;
pub const AppOptions = types.AppOptions;
pub const WindowOptions = types.WindowOptions;

// Events
pub const MouseButton = events.MouseButton;
pub const EvMouse = events.EvMouse;
pub const EvKey = events.EvKey;
pub const EvScroll = events.EvScroll;

// Runtime primitives
pub const App = app_mod.App;
pub const Timer = app_mod.Timer;
pub const Screen = app_mod.Screen;
pub const Window = window_mod.Window;
pub const DrawContext = draw_mod.DrawContext;
pub const Image = image_mod.Image;
pub const Surface = surface_mod.Surface;

// Immediate-mode UI widgets & layout
pub const ui = @import("ui/ui.zig");
pub const layout = ui.layout;

// Exposed only when built with -Dheadless=true
pub const headless = if (platform.is_headless) platform.backend else struct {};

pub const is_headless = platform.is_headless;

test {
    std.testing.refAllDecls(@This());
    _ = types;
    _ = ui;
    _ = ui.layout;
    if (platform.is_headless) {
        _ = platform.backend;
    }
}
