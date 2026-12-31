/**
 * window.mm - macOS NSWindow/NSPanel + NSView backend.
 *
 * Supports:
 * - Always-on-top & non-activating overlay NSPanel (can overlay fullscreen spaces)
 * - Per-pixel transparency (CGContextClearRect on dirtyRect before on_draw)
 * - Exclude from screen capture (NSWindowSharingNone)
 * - Click-through / hit regions / custom hit-test callback
 * - Full mouse, scroll, keyboard, focus, resize, move, close events
 * - Inline IME editing via overlaid NSTextField (temporarily allows key window on panels)
 */

#include "skim_macos_internal.h"

#include <cstring>

/* ============================================================================
 * Keycode & modifier translation (matching src/types.zig Key & Modifiers)
 * ========================================================================= */

static uint16_t skim_macos_key_to_skim(unsigned short vk) {
    switch (vk) {
        // Letters (ANSI layout)
        case 0x00: return 1;  // A
        case 0x0B: return 2;  // B
        case 0x08: return 3;  // C
        case 0x02: return 4;  // D
        case 0x0E: return 5;  // E
        case 0x03: return 6;  // F
        case 0x05: return 7;  // G
        case 0x04: return 8;  // H
        case 0x22: return 9;  // I
        case 0x26: return 10; // J
        case 0x28: return 11; // K
        case 0x25: return 12; // L
        case 0x2E: return 13; // M
        case 0x2D: return 14; // N
        case 0x1F: return 15; // O
        case 0x23: return 16; // P
        case 0x0C: return 17; // Q
        case 0x0F: return 18; // R
        case 0x01: return 19; // S
        case 0x11: return 20; // T
        case 0x20: return 21; // U
        case 0x09: return 22; // V
        case 0x0D: return 23; // W
        case 0x07: return 24; // X
        case 0x10: return 25; // Y
        case 0x06: return 26; // Z

        // Digits
        case 0x1D: return 27; // 0
        case 0x12: return 28; // 1
        case 0x13: return 29; // 2
        case 0x14: return 30; // 3
        case 0x15: return 31; // 4
        case 0x17: return 32; // 5
        case 0x16: return 33; // 6
        case 0x1A: return 34; // 7
        case 0x1C: return 35; // 8
        case 0x19: return 36; // 9

        // Special keys
        case 0x24: return 37; // Return
        case 0x30: return 38; // Tab
        case 0x31: return 39; // Space
        case 0x33: return 40; // Backspace (kVK_Delete)
        case 0x35: return 41; // Escape
        case 0x75: return 42; // Forward Delete
        case 0x73: return 43; // Home
        case 0x77: return 44; // End
        case 0x74: return 45; // Page Up
        case 0x79: return 46; // Page Down

        // Arrows
        case 0x7B: return 47; // Left
        case 0x7C: return 48; // Right
        case 0x7E: return 49; // Up
        case 0x7D: return 50; // Down

        // Function keys
        case 0x7A: return 51; // F1
        case 0x78: return 52; // F2
        case 0x63: return 53; // F3
        case 0x76: return 54; // F4
        case 0x60: return 55; // F5
        case 0x61: return 56; // F6
        case 0x62: return 57; // F7
        case 0x64: return 58; // F8
        case 0x65: return 59; // F9
        case 0x6D: return 60; // F10
        case 0x67: return 61; // F11
        case 0x6F: return 62; // F12

        // Modifiers
        case 0x38: return 63; // Shift L
        case 0x3C: return 64; // Shift R
        case 0x3B: return 65; // Control L
        case 0x3E: return 66; // Control R
        case 0x3A: return 67; // Option L
        case 0x3D: return 68; // Option R
        case 0x37: return 69; // Command

        default: return 0;
    }
}

static uint32_t skim_macos_mods(NSEventModifierFlags flags) {
    uint32_t m = 0;
    if (flags & NSEventModifierFlagShift)   m |= SKIM_MOD_SHIFT;
    if (flags & NSEventModifierFlagControl) m |= SKIM_MOD_CTRL;
    if (flags & NSEventModifierFlagOption)  m |= SKIM_MOD_ALT;
    if (flags & NSEventModifierFlagCommand) m |= SKIM_MOD_COMMAND;
    return m;
}

static NSString* skim_macos_printable_key_text(NSEvent* event) {
    NSString* chars = [event characters];
    if (!chars || chars.length == 0) return nil;
    unichar u0 = [chars characterAtIndex:0];
    uint32_t cp = u0;
    if (u0 >= 0xD800 && u0 <= 0xDBFF && chars.length >= 2) {
        unichar u1 = [chars characterAtIndex:1];
        if (u1 >= 0xDC00 && u1 <= 0xDFFF) {
            cp = 0x10000u + (((uint32_t)(u0 - 0xD800) << 10) | (uint32_t)(u1 - 0xDC00));
        }
    }
    if (cp < 0x20 || cp == 0x7F || (cp >= 0xF700 && cp <= 0xF8FF)) {
        return nil;
    }
    return chars;
}

static int32_t skim_macos_mouse_button(NSEvent* event) {
    switch (event.buttonNumber) {
        case 0: return SKIM_MOUSE_LEFT;
        case 1: return SKIM_MOUSE_RIGHT;
        case 2: return SKIM_MOUSE_MIDDLE;
        default: return SKIM_MOUSE_NONE;
    }
}

/* ============================================================================
 * Cursor mapping
 * ========================================================================= */

static NSCursor* skim_selector_cursor(NSString* selectorName) {
    SEL sel = NSSelectorFromString(selectorName);
    if (!sel || ![NSCursor respondsToSelector:sel]) {
        return [NSCursor crosshairCursor];
    }
    using CursorGetter = id (*)(id, SEL);
    IMP imp = [NSCursor methodForSelector:sel];
    if (!imp) {
        return [NSCursor crosshairCursor];
    }
    id obj = reinterpret_cast<CursorGetter>(imp)([NSCursor class], sel);
    return [obj isKindOfClass:[NSCursor class]] ? (NSCursor*)obj : [NSCursor crosshairCursor];
}

static NSCursor* skim_cursor_for_shape(uint8_t shape) {
    switch (shape) {
        case SKIM_CURSOR_ARROW:       return [NSCursor arrowCursor];
        case SKIM_CURSOR_POINTER:     return [NSCursor pointingHandCursor];
        case SKIM_CURSOR_CROSSHAIR:   return [NSCursor crosshairCursor];
        case SKIM_CURSOR_MOVE:        return [NSCursor openHandCursor];
        case SKIM_CURSOR_RESIZE_EW:   return [NSCursor resizeLeftRightCursor];
        case SKIM_CURSOR_RESIZE_NS:   return [NSCursor resizeUpDownCursor];
        case SKIM_CURSOR_RESIZE_NWSE: return skim_selector_cursor(@"_windowResizeNorthWestSouthEastCursor");
        case SKIM_CURSOR_RESIZE_NESW: return skim_selector_cursor(@"_windowResizeNorthEastSouthWestCursor");
        case SKIM_CURSOR_IBEAM:       return [NSCursor IBeamCursor];
        default:                      return [NSCursor arrowCursor];
    }
}

/* ============================================================================
 * SkimNSWindow & SkimPanel (allow controllable canBecomeKeyWindow)
 * ========================================================================= */

@protocol SkimKeyWindowControl <NSObject>
@property (nonatomic, assign) BOOL allowKeyWindow;
@end

@interface SkimNSWindow : NSWindow <SkimKeyWindowControl>
@property (nonatomic, assign) BOOL allowKeyWindow;
@end

@implementation SkimNSWindow

- (BOOL)canBecomeKeyWindow {
    return self.allowKeyWindow;
}

- (BOOL)canBecomeMainWindow {
    return self.allowKeyWindow;
}

@end

@interface SkimPanel : NSPanel <SkimKeyWindowControl>
@property (nonatomic, assign) BOOL allowKeyWindow;
@end

@implementation SkimPanel

- (BOOL)canBecomeKeyWindow {
    return self.allowKeyWindow;
}

- (BOOL)canBecomeMainWindow {
    return NO;
}

@end

static void skim_set_allow_key_window(NSWindow* win, BOOL allow) {
    if ([win conformsToProtocol:@protocol(SkimKeyWindowControl)]) {
        ((id<SkimKeyWindowControl>)win).allowKeyWindow = allow;
    }
}

static BOOL skim_get_allow_key_window(NSWindow* win) {
    if ([win conformsToProtocol:@protocol(SkimKeyWindowControl)]) {
        return ((id<SkimKeyWindowControl>)win).allowKeyWindow;
    }
    return YES;
}

/* ============================================================================
 * SkimView — flipped NSView driving draw, hit-testing, events, and inline IME
 * ========================================================================= */

@interface SkimView : NSView <NSTextFieldDelegate, NSTextInputClient> {
@public
    SkimWindowFlags flags;
    SkimWindowCallbacks cbs;
    SkimDrawContext* drawCtx;

    // Hit-testing state:
    // -1: default full-window interception (or cbs.on_hit_test if provided)
    //  0: full click-through
    // >0: intercept only rects in hitRegions
    int32_t hitMode;
    std::vector<SkimRect> hitRegions;

    // Pointer tracking & cursor
    NSTrackingArea* trackingArea;
    NSCursor* currentCursor;
    BOOL isHovered;
    CGFloat lastMouseX;
    CGFloat lastMouseY;
    BOOL hasFocus;

    // Inline IME editor
    NSTextField* editField;
    BOOL editing;
    BOOL savedAllowKeyWindow;
    BOOL savedIgnoresMouseEvents;
    CGFloat lastScale;

    // Canvas IME (live WYSIWYG text editing)
    BOOL imeActive;
    SkimRect imeRect;
    NSString* markedText;
    NSRange markedSelRange;
    BOOL imeHandledKey;
}

- (void)finishTextEditCommit:(BOOL)commit;
- (void)updateFocusState:(BOOL)focused;

@end

@implementation SkimView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self->flags = 0;
        std::memset(&self->cbs, 0, sizeof(self->cbs));
        self->drawCtx = [[SkimDrawContext alloc] init];
        self->hitMode = -1;
        self->trackingArea = nil;
        self->currentCursor = [NSCursor arrowCursor];
        self->isHovered = NO;
        self->lastMouseX = 0;
        self->lastMouseY = 0;
        self->hasFocus = NO;
        self->editField = nil;
        self->editing = NO;
        self->savedAllowKeyWindow = YES;
        self->savedIgnoresMouseEvents = NO;
        self->lastScale = 1.0;
        self->imeActive = NO;
        self->imeRect = {0, 0, 0, 0};
        self->markedText = nil;
        self->markedSelRange = NSMakeRange(NSNotFound, 0);
        self->imeHandledKey = NO;
        self.wantsLayer = NO;
        self.clipsToBounds = YES;
    }
    return self;
}

- (void)dealloc {
    if (self->trackingArea) {
        [self removeTrackingArea:self->trackingArea];
        self->trackingArea = nil;
    }
    if (self->editField) {
        self->editField.delegate = nil;
        self->editField = nil;
    }
}

- (BOOL)isFlipped {
    return YES;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)isOpaque {
    return (self->flags & SKIM_WIN_TRANSPARENT) == 0;
}

- (void)updateFocusState:(BOOL)focused {
    if (self->hasFocus == focused) return;
    self->hasFocus = focused;
    if (self->cbs.on_focus) {
        self->cbs.on_focus(self->cbs.ctx, focused ? true : false);
    }
}

- (BOOL)becomeFirstResponder {
    [self updateFocusState:YES];
    return YES;
}

- (BOOL)resignFirstResponder {
    [self updateFocusState:NO];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef cg = [[NSGraphicsContext currentContext] CGContext];
    if (!cg) return;

    if (self->flags & SKIM_WIN_TRANSPARENT) {
        CGContextClearRect(cg, dirtyRect);
    }

    if (!self->cbs.on_draw) return;

    NSSize sz = self.bounds.size;
    skim_draw_ctx_begin(self->drawCtx, cg, sz.width, sz.height, dirtyRect);
    self->cbs.on_draw(self->cbs.ctx, (__bridge SkimDrawCtx)self->drawCtx);
    skim_draw_ctx_end(self->drawCtx);
}

- (NSView*)hitTest:(NSPoint)point {
    // AppKit passes `point` in the superview's coordinate space (unflipped).
    //
    // WindowServer constraint: true click-through to underlying apps only works
    // over fully transparent (alpha == 0) pixels or when count == 0 sets
    // `window.ignoresMouseEvents = YES`. For hitMode > 0 or on_hit_test, if a
    // pixel has alpha > 0 WindowServer has already routed the event to this
    // process, so returning nil drops the click inside the app rather than
    // forwarding it behind the window (avoiding intrusive global event monitors).
    NSPoint local = [self convertPoint:point fromView:self.superview];
    if (!NSPointInRect(local, self.bounds)) {
        return nil;
    }

    // Active inline text editor always receives clicks inside its bounds.
    if (self->editing && self->editField && NSPointInRect(local, self->editField.frame)) {
        return [super hitTest:point];
    }

    if (self->hitMode == 0) {
        return nil;
    }

    if (self->hitMode > 0) {
        for (const SkimRect& r : self->hitRegions) {
            if (local.x >= r.x && local.x < r.x + r.w &&
                local.y >= r.y && local.y < r.y + r.h) {
                return self;
            }
        }
        return nil;
    }

    if (self->cbs.on_hit_test) {
        return self->cbs.on_hit_test(self->cbs.ctx, (float)local.x, (float)local.y) ? self : nil;
    }

    return [super hitTest:point];
}

- (void)resetCursorRects {
    if (self->currentCursor) {
        [self addCursorRect:self.bounds cursor:self->currentCursor];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self->trackingArea) {
        [self removeTrackingArea:self->trackingArea];
        self->trackingArea = nil;
    }
    NSTrackingAreaOptions opts = NSTrackingMouseEnteredAndExited |
                                 NSTrackingMouseMoved |
                                 NSTrackingActiveAlways |
                                 NSTrackingInVisibleRect;
    self->trackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                      options:opts
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:self->trackingArea];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self updateTrackingAreas];
}

/* ---- Pointer helpers ---- */

- (void)dispatchMouseDown:(NSEvent*)event button:(int32_t)button {
    NSWindow* win = self.window;
    if (win && [win canBecomeKeyWindow]) {
        [win makeFirstResponder:self];
    }
    NSPoint pt = [self convertPoint:[event locationInWindow] fromView:nil];
    float lx = (float)self->lastMouseX;
    float ly = (float)self->lastMouseY;
    self->lastMouseX = pt.x;
    self->lastMouseY = pt.y;
    if (self->cbs.on_mouse_down) {
        self->cbs.on_mouse_down(
            self->cbs.ctx,
            (float)pt.x, (float)pt.y,
            lx, ly,
            button,
            (int32_t)event.clickCount,
            skim_macos_mods(event.modifierFlags)
        );
    }
}

- (void)dispatchMouseUp:(NSEvent*)event button:(int32_t)button {
    NSPoint pt = [self convertPoint:[event locationInWindow] fromView:nil];
    float lx = (float)self->lastMouseX;
    float ly = (float)self->lastMouseY;
    self->lastMouseX = pt.x;
    self->lastMouseY = pt.y;
    if (self->cbs.on_mouse_up) {
        self->cbs.on_mouse_up(
            self->cbs.ctx,
            (float)pt.x, (float)pt.y,
            lx, ly,
            button,
            (int32_t)event.clickCount,
            skim_macos_mods(event.modifierFlags)
        );
    }
}

- (void)dispatchMouseDrag:(NSEvent*)event button:(int32_t)button {
    NSPoint pt = [self convertPoint:[event locationInWindow] fromView:nil];
    float lx = (float)self->lastMouseX;
    float ly = (float)self->lastMouseY;
    self->lastMouseX = pt.x;
    self->lastMouseY = pt.y;
    if (self->cbs.on_mouse_drag) {
        self->cbs.on_mouse_drag(
            self->cbs.ctx,
            (float)pt.x, (float)pt.y,
            lx, ly,
            button,
            (int32_t)event.clickCount,
            skim_macos_mods(event.modifierFlags)
        );
    }
}

- (void)mouseDown:(NSEvent*)event       { [self dispatchMouseDown:event button:SKIM_MOUSE_LEFT]; }
- (void)rightMouseDown:(NSEvent*)event  { [self dispatchMouseDown:event button:SKIM_MOUSE_RIGHT]; }
- (void)otherMouseDown:(NSEvent*)event  { [self dispatchMouseDown:event button:skim_macos_mouse_button(event)]; }

- (void)mouseUp:(NSEvent*)event         { [self dispatchMouseUp:event button:SKIM_MOUSE_LEFT]; }
- (void)rightMouseUp:(NSEvent*)event    { [self dispatchMouseUp:event button:SKIM_MOUSE_RIGHT]; }
- (void)otherMouseUp:(NSEvent*)event    { [self dispatchMouseUp:event button:skim_macos_mouse_button(event)]; }

- (void)mouseDragged:(NSEvent*)event      { [self dispatchMouseDrag:event button:SKIM_MOUSE_LEFT]; }
- (void)rightMouseDragged:(NSEvent*)event { [self dispatchMouseDrag:event button:SKIM_MOUSE_RIGHT]; }
- (void)otherMouseDragged:(NSEvent*)event { [self dispatchMouseDrag:event button:skim_macos_mouse_button(event)]; }

- (void)mouseMoved:(NSEvent*)event {
    NSPoint pt = [self convertPoint:[event locationInWindow] fromView:nil];
    float lx = (float)self->lastMouseX;
    float ly = (float)self->lastMouseY;
    self->lastMouseX = pt.x;
    self->lastMouseY = pt.y;
    if (self->cbs.on_mouse_move) {
        self->cbs.on_mouse_move(
            self->cbs.ctx,
            (float)pt.x, (float)pt.y,
            lx, ly,
            SKIM_MOUSE_NONE,
            0,
            skim_macos_mods(event.modifierFlags)
        );
    }
}

- (void)mouseEntered:(NSEvent*)event {
    (void)event;
    self->isHovered = YES;
    if (self->currentCursor) {
        [self->currentCursor set];
    }
    if (self->cbs.on_mouse_enter) {
        self->cbs.on_mouse_enter(self->cbs.ctx);
    }
}

- (void)mouseExited:(NSEvent*)event {
    (void)event;
    self->isHovered = NO;
    if (self->cbs.on_mouse_exit) {
        self->cbs.on_mouse_exit(self->cbs.ctx);
    }
}

- (void)scrollWheel:(NSEvent*)event {
    if (self->cbs.on_scroll) {
        self->cbs.on_scroll(self->cbs.ctx, (float)event.scrollingDeltaX, (float)event.scrollingDeltaY);
    }
}

/* ---- Keyboard ---- */

- (void)keyDown:(NSEvent*)event {
    // Do not call [super keyDown:] to avoid NSBeep for unhandled keys.
    if (self->imeActive) {
        self->imeHandledKey = NO;
        [self interpretKeyEvents:@[event]];
        if (self->imeHandledKey) return;
    }
    if (!self->cbs.on_key_down) return;
    uint16_t key = skim_macos_key_to_skim(event.keyCode);
    NSString* chars = skim_macos_printable_key_text(event);
    const char* text = chars ? [chars UTF8String] : NULL;
    int32_t textLen = text ? (int32_t)std::strlen(text) : 0;
    self->cbs.on_key_down(self->cbs.ctx, key, skim_macos_mods(event.modifierFlags), text, textLen);
}

- (void)keyUp:(NSEvent*)event {
    if (!self->cbs.on_key_up) return;
    uint16_t key = skim_macos_key_to_skim(event.keyCode);
    NSString* chars = skim_macos_printable_key_text(event);
    const char* text = chars ? [chars UTF8String] : NULL;
    int32_t textLen = text ? (int32_t)std::strlen(text) : 0;
    self->cbs.on_key_up(self->cbs.ctx, key, skim_macos_mods(event.modifierFlags), text, textLen);
}

/* ---- Inline IME editing ---- */

- (void)finishTextEditCommit:(BOOL)commit {
    if (!self->editing) return;
    self->editing = NO;

    NSTextField* tf = self->editField;
    self->editField = nil;

    NSString* val = (commit && tf) ? [tf stringValue] : nil;
    if (tf) {
        tf.delegate = nil;
        [tf removeFromSuperview];
    }

    NSWindow* win = self.window;
    if (win) {
        skim_set_allow_key_window(win, self->savedAllowKeyWindow);
        win.ignoresMouseEvents = self->savedIgnoresMouseEvents;
        if (self->savedAllowKeyWindow) {
            [win makeFirstResponder:self];
        }
    }

    if (commit && self->cbs.on_edit_commit) {
        const char* utf8 = val ? [val UTF8String] : "";
        self->cbs.on_edit_commit(self->cbs.ctx, utf8 ? utf8 : "");
    }

    [self setNeedsDisplay:YES];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)commandSelector {
    (void)control;
    (void)textView;
    if (commandSelector == @selector(cancelOperation:)) {
        [self finishTextEditCommit:NO];
        return YES;
    }
    return NO;
}

- (void)controlTextDidEndEditing:(NSNotification*)note {
    (void)note;
    [self finishTextEditCommit:YES];
}

/* ---- NSTextInputClient (canvas IME) ---- */

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
    (void)replacementRange;
    NSString* str = [string isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString*)string string] : (NSString*)string;
    self->markedText = nil;
    self->markedSelRange = NSMakeRange(NSNotFound, 0);
    if (self->cbs.on_ime_preedit) {
        self->cbs.on_ime_preedit(self->cbs.ctx, "", 0u);
    }
    if (str && str.length > 0 && self->cbs.on_text_input) {
        const char* utf8 = [str UTF8String];
        if (utf8 && utf8[0] != '\0') {
            self->cbs.on_text_input(self->cbs.ctx, utf8);
        }
    }
    self->imeHandledKey = YES;
}

- (void)setMarkedText:(id)string selectedRange:(NSRange)selectedRange replacementRange:(NSRange)replacementRange {
    (void)replacementRange;
    NSString* str = [string isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString*)string string] : (NSString*)string;
    self->markedText = (str && str.length > 0) ? [str copy] : nil;
    self->markedSelRange = self->markedText ? selectedRange : NSMakeRange(NSNotFound, 0);
    if (self->cbs.on_ime_preedit) {
        const char* utf8 = self->markedText ? [self->markedText UTF8String] : "";
        uint32_t cp = (selectedRange.location != NSNotFound) ? (uint32_t)selectedRange.location : 0u;
        self->cbs.on_ime_preedit(self->cbs.ctx, utf8 ? utf8 : "", cp);
    }
    self->imeHandledKey = YES;
}

- (void)unmarkText {
    self->markedText = nil;
    self->markedSelRange = NSMakeRange(NSNotFound, 0);
    if (self->cbs.on_ime_preedit) {
        self->cbs.on_ime_preedit(self->cbs.ctx, "", 0u);
    }
}

- (NSRange)selectedRange {
    return NSMakeRange(0, 0);
}

- (NSRange)markedRange {
    if (self->markedText && self->markedText.length > 0) {
        return NSMakeRange(0, self->markedText.length);
    }
    return NSMakeRange(NSNotFound, 0);
}

- (BOOL)hasMarkedText {
    return self->markedText != nil && self->markedText.length > 0;
}

- (NSAttributedString*)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
    (void)range;
    (void)actualRange;
    return nil;
}

- (NSArray<NSAttributedStringKey>*)validAttributesForMarkedText {
    return @[];
}

- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
    (void)range;
    (void)actualRange;
    NSRect local = NSMakeRect(self->imeRect.x, self->imeRect.y, self->imeRect.w, self->imeRect.h);
    NSRect inWin = [self convertRect:local toView:nil];
    return self.window ? [self.window convertRectToScreen:inWin] : inWin;
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point {
    (void)point;
    return 0;
}

- (void)doCommandBySelector:(SEL)selector {
    (void)selector;
    self->imeHandledKey = NO;
}

@end

/* ============================================================================
 * SkimWindowDelegate — routes window lifecycle events to SkimView callbacks
 * ========================================================================= */

@interface SkimWindowDelegate : NSObject <NSWindowDelegate> {
@public
    __weak SkimView* view;
}
@end

@implementation SkimWindowDelegate

- (BOOL)windowShouldClose:(NSWindow*)sender {
    (void)sender;
    SkimView* v = self->view;
    if (v && v->cbs.on_close) {
        return v->cbs.on_close(v->cbs.ctx) ? YES : NO;
    }
    return YES;
}

- (void)windowDidResize:(NSNotification*)notification {
    NSWindow* win = (NSWindow*)[notification object];
    SkimView* v = self->view;
    if (v && v->cbs.on_resize) {
        NSRect content = [win contentRectForFrameRect:win.frame];
        v->cbs.on_resize(v->cbs.ctx, (float)content.size.width, (float)content.size.height);
    }
}

- (void)windowDidMove:(NSNotification*)notification {
    NSWindow* win = (NSWindow*)[notification object];
    SkimView* v = self->view;
    if (v && v->cbs.on_moved) {
        SkimRect r = skim_macos_rect_from_cocoa(win.frame);
        v->cbs.on_moved(v->cbs.ctx, r.x, r.y);
    }
}

- (void)windowDidBecomeKey:(NSNotification*)notification {
    (void)notification;
    SkimView* v = self->view;
    if (v) {
        [v updateFocusState:YES];
    }
}

- (void)windowDidResignKey:(NSNotification*)notification {
    (void)notification;
    SkimView* v = self->view;
    if (v) {
        [v updateFocusState:NO];
    }
}

- (void)windowDidChangeBackingProperties:(NSNotification*)notification {
    NSWindow* win = (NSWindow*)[notification object];
    SkimView* v = self->view;
    if (!v || !win) return;
    CGFloat newScale = win.backingScaleFactor;
    if (newScale > 0.0 && newScale != v->lastScale) {
        v->lastScale = newScale;
        [win invalidateCursorRectsForView:v];
        [v setNeedsDisplay:YES];
        if (v->cbs.on_dpi_change) {
            v->cbs.on_dpi_change(v->cbs.ctx, (float)newScale);
        }
    }
}

@end

/* ============================================================================
 * Window handle wrapper (strong-refs NSWindow + delegate + SkimView)
 * ========================================================================= */

@interface SkimWindowHandle : NSObject {
@public
    NSWindow* window;
    SkimView* view;
    SkimWindowDelegate* delegate;
    SkimWindowFlags flags;
}
@end

@implementation SkimWindowHandle
@end

static inline SkimWindowHandle* skim_win_handle(SkimWindow win) {
    return win ? (__bridge SkimWindowHandle*)win : nil;
}

/* ============================================================================
 * C ABI implementation
 * ========================================================================= */

extern "C" {

SkimWindow skim_os_window_create(
    const char* title,
    SkimWindowFlags flags,
    SkimRect frame,
    bool has_pos,
    const SkimWindowCallbacks* cbs
) {
    @autoreleasepool {
        bool nonActivating = (flags & SKIM_WIN_NON_ACTIVATING) != 0;
        bool alwaysOnTop = (flags & SKIM_WIN_ALWAYS_ON_TOP) != 0;
        bool fullscreen = (flags & SKIM_WIN_FULLSCREEN) != 0;
        bool usePanel = alwaysOnTop || nonActivating || fullscreen;

        NSWindowStyleMask styleMask = 0;
        if (flags & SKIM_WIN_TITLE)    styleMask |= NSWindowStyleMaskTitled;
        if (flags & SKIM_WIN_RESIZABLE) styleMask |= NSWindowStyleMaskResizable;
        if (flags & SKIM_WIN_CLOSE)    styleMask |= NSWindowStyleMaskClosable;
        if (flags & (SKIM_WIN_MINIMIZE | SKIM_WIN_MAXIMIZE)) {
            styleMask |= NSWindowStyleMaskMiniaturizable;
        }
        if (styleMask == 0) {
            styleMask = NSWindowStyleMaskBorderless;
        }
        if (usePanel && nonActivating) {
            styleMask |= NSWindowStyleMaskNonactivatingPanel;
        }

        NSRect initialRect = has_pos
            ? skim_macos_rect_to_cocoa(frame)
            : NSMakeRect(0, 0, (CGFloat)frame.w, (CGFloat)frame.h);

        NSWindow* window = nil;
        if (usePanel) {
            SkimPanel* panel = [[SkimPanel alloc] initWithContentRect:initialRect
                                                            styleMask:styleMask
                                                              backing:NSBackingStoreBuffered
                                                                defer:NO];
            panel.hidesOnDeactivate = NO;
            if (nonActivating) {
                panel.floatingPanel = YES;
                panel.becomesKeyOnlyIfNeeded = YES;
                panel.allowKeyWindow = NO;
            } else {
                panel.allowKeyWindow = YES;
            }
            window = panel;
        } else {
            SkimNSWindow* win = [[SkimNSWindow alloc] initWithContentRect:initialRect
                                                                styleMask:styleMask
                                                                  backing:NSBackingStoreBuffered
                                                                    defer:NO];
            win.allowKeyWindow = YES;
            window = win;
        }

        // Match exact requested outer frame when titled and explicitly positioned.
        if (has_pos) {
            [window setFrame:skim_macos_rect_to_cocoa(frame) display:NO];
        } else {
            [window center];
        }

        // Hide individual titlebar buttons if requested off while titled.
        if (flags & SKIM_WIN_TITLE) {
            NSButton* minBtn = [window standardWindowButton:NSWindowMiniaturizeButton];
            if (minBtn && !(flags & SKIM_WIN_MINIMIZE)) {
                minBtn.hidden = YES;
            }
            NSButton* zoomBtn = [window standardWindowButton:NSWindowZoomButton];
            if (zoomBtn && !(flags & SKIM_WIN_MAXIMIZE)) {
                zoomBtn.hidden = YES;
            }
        }

        if (fullscreen || alwaysOnTop) {
            window.level = fullscreen ? NSScreenSaverWindowLevel : NSStatusWindowLevel;
            window.collectionBehavior =
                NSWindowCollectionBehaviorCanJoinAllSpaces |
                NSWindowCollectionBehaviorFullScreenAuxiliary |
                NSWindowCollectionBehaviorStationary;
        }

        if (flags & SKIM_WIN_TRANSPARENT) {
            window.opaque = NO;
            window.backgroundColor = [NSColor clearColor];
        }

        if (flags & SKIM_WIN_NO_SHADOW) {
            window.hasShadow = NO;
        }

        if (flags & SKIM_WIN_EXCLUDE_FROM_CAPTURE) {
            window.sharingType = NSWindowSharingNone;
        }

        window.releasedWhenClosed = NO;
        window.acceptsMouseMovedEvents = YES;
        [window setTitle:[NSString stringWithUTF8String:(title ? title : "")]];

        NSRect contentBounds = [window contentRectForFrameRect:window.frame];
        SkimView* view = [[SkimView alloc] initWithFrame:NSMakeRect(0, 0, contentBounds.size.width, contentBounds.size.height)];
        view->flags = flags;
        view->lastScale = window.backingScaleFactor > 0.0 ? window.backingScaleFactor : 1.0;
        if (cbs) {
            view->cbs = *cbs;
        }
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        window.contentView = view;

        SkimWindowDelegate* delegate = [[SkimWindowDelegate alloc] init];
        delegate->view = view;
        window.delegate = delegate;

        SkimWindowHandle* handle = [[SkimWindowHandle alloc] init];
        handle->window = window;
        handle->view = view;
        handle->delegate = delegate;
        handle->flags = flags;

        return (__bridge_retained void*)handle;
    }
}

void skim_os_window_destroy(SkimWindow win) {
    if (!win) return;
    @autoreleasepool {
        SkimWindowHandle* h = (__bridge_transfer SkimWindowHandle*)win;
        if (h->view && h->view->editField) {
            h->view->editing = NO;
            h->view->editField.delegate = nil;
            [h->view->editField removeFromSuperview];
            h->view->editField = nil;
        }
        if (h->window) {
            h->window.delegate = nil;
            [h->window orderOut:nil];
            [h->window close];
            h->window = nil;
        }
        h->delegate = nil;
        h->view = nil;
    }
}

void skim_os_window_set_title(SkimWindow win, const char* title) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->window setTitle:[NSString stringWithUTF8String:(title ? title : "")]];
    }
}

void skim_os_window_set_frame(SkimWindow win, SkimRect frame) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->window setFrame:skim_macos_rect_to_cocoa(frame) display:YES];
    }
}

SkimRect skim_os_window_get_frame(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) {
        SkimRect empty = { 0, 0, 0, 0 };
        return empty;
    }
    @autoreleasepool {
        return skim_macos_rect_from_cocoa(h->window.frame);
    }
}

SkimSize skim_os_window_get_client_size(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) {
        SkimSize empty = { 0, 0 };
        return empty;
    }
    @autoreleasepool {
        NSRect content = [h->window contentRectForFrameRect:h->window.frame];
        SkimSize sz;
        sz.width = (float)content.size.width;
        sz.height = (float)content.size.height;
        return sz;
    }
}

void skim_os_window_show(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        if (h->flags & SKIM_WIN_NON_ACTIVATING) {
            [h->window orderFrontRegardless];
        } else {
            [h->window makeKeyAndOrderFront:nil];
        }
    }
}

void skim_os_window_hide(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->window orderOut:nil];
    }
}

void skim_os_window_center(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->window center];
    }
}

float skim_os_window_dpi_scale(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return skim_os_app_dpi_scale();
    @autoreleasepool {
        return (float)h->window.backingScaleFactor;
    }
}

void skim_os_window_redraw(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->view setNeedsDisplay:YES];
    }
}

void skim_os_window_redraw_rect(SkimWindow win, SkimRect rect) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->view setNeedsDisplayInRect:NSMakeRect(rect.x, rect.y, rect.w, rect.h)];
    }
}

void skim_os_window_set_opacity(SkimWindow win, float alpha) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    float a = !(alpha == alpha) ? 1.0f : alpha;
    if (a < 0.0f) a = 0.0f;
    if (a > 1.0f) a = 1.0f;
    @autoreleasepool {
        [h->window setAlphaValue:(CGFloat)a];
    }
}

void skim_os_window_set_icon(SkimWindow win, uint32_t width, uint32_t height, const uint8_t* rgba) {
    (void)win;
    (void)width;
    (void)height;
    (void)rgba;
}

void skim_os_window_focus(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        if ([h->window isMiniaturized]) {
            [h->window deminiaturize:nil];
        }
        [NSApp activateIgnoringOtherApps:YES];
        [h->window makeKeyAndOrderFront:nil];
    }
}

void skim_os_window_set_cursor(SkimWindow win, uint8_t shape) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        NSCursor* cursor = skim_cursor_for_shape(shape);
        h->view->currentCursor = cursor;
        [h->window invalidateCursorRectsForView:h->view];
        if (h->view->isHovered && cursor) {
            [cursor set];
        }
    }
}

void skim_os_window_set_hit_regions(SkimWindow win, const SkimRect* regions, int32_t count) {
    // macOS WindowServer constraint:
    // - count == 0 sets `ignoresMouseEvents = YES` for true system-wide click-through.
    // - count > 0 (or on_hit_test when count < 0) keeps `ignoresMouseEvents = NO`;
    //   underlying apps receive clicks over alpha == 0 pixels (e.g. clearRect cutouts),
    //   whereas returning nil from hitTest: over alpha > 0 pixels drops the event
    //   rather than passing it through (no intrusive global monitors are installed).
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        SkimView* v = h->view;
        if (count < 0) {
            v->hitMode = -1;
            v->hitRegions.clear();
            if (!v->editing) {
                h->window.ignoresMouseEvents = NO;
            } else {
                v->savedIgnoresMouseEvents = NO;
            }
        } else if (count == 0 || !regions) {
            v->hitMode = 0;
            v->hitRegions.clear();
            if (!v->editing) {
                h->window.ignoresMouseEvents = YES;
            } else {
                v->savedIgnoresMouseEvents = YES;
            }
        } else {
            v->hitRegions.assign(regions, regions + count);
            v->hitMode = count;
            if (!v->editing) {
                h->window.ignoresMouseEvents = NO;
            } else {
                v->savedIgnoresMouseEvents = NO;
            }
        }
    }
}

void skim_os_window_begin_text_edit(SkimWindow win, SkimRect rect, const char* text) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        SkimView* v = h->view;
        NSWindow* w = h->window;

        // Replace any existing editor without firing a commit.
        if (v->editField) {
            v->editing = NO;
            v->editField.delegate = nil;
            [v->editField removeFromSuperview];
            v->editField = nil;
        } else {
            v->savedAllowKeyWindow = skim_get_allow_key_window(w);
            v->savedIgnoresMouseEvents = w.ignoresMouseEvents;
        }

        // Temporarily allow key focus and pointer delivery so IME works on non-activating panels.
        skim_set_allow_key_window(w, YES);
        w.ignoresMouseEvents = NO;

        NSTextField* tf = [[NSTextField alloc] initWithFrame:NSMakeRect(rect.x, rect.y, rect.w, rect.h)];
        NSString* s = text ? [NSString stringWithUTF8String:text] : nil;
        tf.stringValue = s ? s : @"";
        tf.font = [NSFont systemFontOfSize:13.0];
        tf.bezeled = YES;
        tf.bezelStyle = NSTextFieldRoundedBezel;
        tf.drawsBackground = YES;
        tf.editable = YES;
        tf.selectable = YES;
        tf.delegate = v;

        v->editField = tf;
        v->editing = YES;
        [v addSubview:tf];

        // Defer focus to the next runloop tick so any active mouseDown unwinds first.
        __weak SkimView* weakView = v;
        __weak NSWindow* weakWin = w;
        dispatch_async(dispatch_get_main_queue(), ^{
            SkimView* sv = weakView;
            NSWindow* sw = weakWin;
            if (!sv || !sw || sv->editField != tf || !sv->editing) return;
            if (skim_macos_is_accessory() && (sv->flags & SKIM_WIN_NON_ACTIVATING)) {
                [NSApp activateIgnoringOtherApps:YES];
            }
            [sw makeKeyWindow];
            [sw makeFirstResponder:tf];
            NSText* ed = [sw fieldEditor:NO forObject:tf];
            if (ed) {
                [ed setSelectedRange:NSMakeRange(0, [[ed string] length])];
            }
        });
    }
}

void skim_os_window_end_text_edit(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        [h->view finishTextEditCommit:NO];
    }
}

void skim_os_window_begin_ime(SkimWindow win, SkimRect rect) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        SkimView* v = h->view;
        [v finishTextEditCommit:NO];
        v->imeActive = YES;
        v->imeRect = rect;
        v->markedText = nil;
        v->markedSelRange = NSMakeRange(NSNotFound, 0);
        if (h->window) {
            [h->window makeFirstResponder:v];
        }
    }
}

void skim_os_window_set_ime_rect(SkimWindow win, SkimRect rect) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        h->view->imeRect = rect;
    }
}

void skim_os_window_end_ime(SkimWindow win) {
    SkimWindowHandle* h = skim_win_handle(win);
    if (!h) return;
    @autoreleasepool {
        SkimView* v = h->view;
        v->imeActive = NO;
        [v unmarkText];
        [v.inputContext discardMarkedText];
    }
}

SkimCapabilities skim_os_window_capabilities(SkimWindow win) {
    (void)win;
    return skim_macos_default_capabilities();
}

} /* extern "C" */
