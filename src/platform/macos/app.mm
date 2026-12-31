/**
 * app.mm - macOS Application, Screen, Dispatch, and Timer backend.
 *
 * Implements skim_os_app_*, skim_os_dispatch_main, skim_os_timer_*,
 * skim_os_screen_*, and skim_os_capabilities.
 */

#include "skim_macos_internal.h"

#include <cstring>

static bool s_is_accessory = false;
static float s_dpi_scale = 1.0f;

@class SkimAppDelegate;
static SkimAppDelegate* s_app_delegate = nil;

/* ============================================================================
 * Coordinate conversion helpers (primary screen top-left Y-down <-> Cocoa Y-up)
 * ========================================================================= */

bool skim_macos_is_accessory(void) {
    return s_is_accessory;
}

CGFloat skim_macos_primary_screen_height(void) {
    NSArray<NSScreen*>* screens = [NSScreen screens];
    if (screens.count > 0) {
        return screens.firstObject.frame.size.height;
    }
    NSScreen* mainScreen = [NSScreen mainScreen];
    if (mainScreen) {
        return mainScreen.frame.size.height;
    }
    return 0.0;
}

NSRect skim_macos_rect_to_cocoa(SkimRect r) {
    CGFloat primaryH = skim_macos_primary_screen_height();
    return NSMakeRect(
        (CGFloat)r.x,
        primaryH - ((CGFloat)r.y + (CGFloat)r.h),
        (CGFloat)r.w,
        (CGFloat)r.h
    );
}

SkimRect skim_macos_rect_from_cocoa(NSRect r) {
    CGFloat primaryH = skim_macos_primary_screen_height();
    SkimRect out;
    out.x = (float)r.origin.x;
    out.y = (float)(primaryH - (r.origin.y + r.size.height));
    out.w = (float)r.size.width;
    out.h = (float)r.size.height;
    return out;
}

SkimCapabilities skim_macos_default_capabilities(void) {
    SkimCapabilities caps;
    caps.per_pixel_alpha_supported = true;
    caps.exclude_from_capture_supported = true;
    caps.hit_test_callback_supported = true;
    caps.hit_regions_supported = true;
    caps.is_wayland = false;
    caps._pad[0] = 0;
    caps._pad[1] = 0;
    caps._pad[2] = 0;
    return caps;
}

/* ============================================================================
 * NSApplicationDelegate
 * ========================================================================= */

@interface SkimAppDelegate : NSObject <NSApplicationDelegate> {
@public
    BOOL terminateAfterLastWindowClosed;
}
@end

@implementation SkimAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    (void)notification;
    if (s_is_accessory || [NSApp mainMenu] != nil) {
        return;
    }

    NSMenu* menubar = [[NSMenu alloc] init];
    NSMenuItem* appMenuItem = [[NSMenuItem alloc] init];
    [menubar addItem:appMenuItem];
    [NSApp setMainMenu:menubar];

    NSMenu* appMenu = [[NSMenu alloc] init];
    NSString* appName = [[NSProcessInfo processInfo] processName];
    [appMenu addItemWithTitle:[NSString stringWithFormat:@"Quit %@", appName]
                       action:@selector(terminate:)
                keyEquivalent:@"q"];
    [appMenuItem setSubmenu:appMenu];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
    (void)sender;
    return self->terminateAfterLastWindowClosed;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)sender {
    (void)sender;
    return NSTerminateNow;
}

@end

/* ============================================================================
 * NSTimer target wrapper (scheduled in NSRunLoopCommonModes)
 * ========================================================================= */

@interface SkimTimerTarget : NSObject {
@public
    SkimTimerFn cb;
    void* ctx;
    NSTimer* timer;
}
- (void)fire:(NSTimer*)sender;
@end

@implementation SkimTimerTarget

- (void)fire:(NSTimer*)sender {
    (void)sender;
    if (self->cb && self->timer && [self->timer isValid]) {
        self->cb(self->ctx);
    }
}

@end

/* ============================================================================
 * C ABI implementation
 * ========================================================================= */

extern "C" {

void skim_os_app_init(bool accessory) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        s_is_accessory = accessory;
        NSApplicationActivationPolicy policy = accessory
            ? NSApplicationActivationPolicyAccessory
            : NSApplicationActivationPolicyRegular;
        [NSApp setActivationPolicy:policy];

        s_app_delegate = [[SkimAppDelegate alloc] init];
        s_app_delegate->terminateAfterLastWindowClosed = accessory ? NO : YES;
        [NSApp setDelegate:s_app_delegate];

        NSArray<NSScreen*>* screens = [NSScreen screens];
        NSScreen* screen = screens.count > 0 ? screens.firstObject : [NSScreen mainScreen];
        if (screen) {
            s_dpi_scale = (float)screen.backingScaleFactor;
        }
    }
}

void skim_os_app_run(void) {
    @autoreleasepool {
        if (!s_is_accessory) {
            [NSApp activateIgnoringOtherApps:YES];
        }
        [NSApp run];
    }
}

void skim_os_app_quit(void) {
    @autoreleasepool {
        [NSApp terminate:nil];
    }
}

float skim_os_app_dpi_scale(void) {
    @autoreleasepool {
        NSArray<NSScreen*>* screens = [NSScreen screens];
        NSScreen* screen = screens.count > 0 ? screens.firstObject : [NSScreen mainScreen];
        if (screen) {
            s_dpi_scale = (float)screen.backingScaleFactor;
        }
        return s_dpi_scale;
    }
}

float skim_os_app_ui_scale(void) {
    return 1.0f;
}

bool skim_os_app_is_dark_mode(void) {
    @autoreleasepool {
        if (@available(macOS 10.14, *)) {
            NSAppearance* app = [NSApp effectiveAppearance];
            if (app) {
                NSAppearanceName match = [app bestMatchFromAppearancesWithNames:@[
                    NSAppearanceNameAqua,
                    NSAppearanceNameDarkAqua
                ]];
                return [match isEqualToString:NSAppearanceNameDarkAqua];
            }
        }
        return false;
    }
}

const char* skim_os_app_preferred_language(void) {
    thread_local char buf[64];
    buf[0] = '\0';
    @autoreleasepool {
        NSArray<NSString*>* langs = [NSLocale preferredLanguages];
        NSString* first = langs.firstObject;
        if (first) {
            const char* s = [first UTF8String];
            if (s) {
                std::strncpy(buf, s, sizeof(buf) - 1);
                buf[sizeof(buf) - 1] = '\0';
            }
        }
    }
    return buf;
}

void skim_os_dispatch_main(SkimDispatchFn cb, void* ctx) {
    if (!cb) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        cb(ctx);
    });
}

SkimTimer skim_os_timer_start(uint32_t interval_ms, SkimTimerFn cb, void* ctx) {
    if (!cb) return NULL;
    @autoreleasepool {
        double interval_sec = (double)interval_ms / 1000.0;
        SkimTimerTarget* target = [[SkimTimerTarget alloc] init];
        target->cb = cb;
        target->ctx = ctx;

        NSTimer* t = [NSTimer timerWithTimeInterval:interval_sec
                                             target:target
                                           selector:@selector(fire:)
                                           userInfo:nil
                                            repeats:YES];
        target->timer = t;
        // Common modes so timers keep firing during mouse drags, resizing, and menus.
        [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
        return (__bridge_retained void*)target;
    }
}

void skim_os_timer_stop(SkimTimer timer) {
    if (!timer) return;
    @autoreleasepool {
        SkimTimerTarget* target = (__bridge_transfer SkimTimerTarget*)timer;
        target->cb = NULL;
        target->ctx = NULL;
        if (target->timer) {
            [target->timer invalidate];
            target->timer = nil;
        }
    }
}

uint32_t skim_os_screen_count(void) {
    @autoreleasepool {
        return (uint32_t)[NSScreen screens].count;
    }
}

uint32_t skim_os_screen_list(SkimScreenInfo* out, uint32_t cap) {
    if (!out || cap == 0) return 0;
    @autoreleasepool {
        NSArray<NSScreen*>* screens = [NSScreen screens];
        uint32_t count = (uint32_t)screens.count;
        if (count > cap) count = cap;
        for (uint32_t i = 0; i < count; ++i) {
            NSScreen* s = screens[i];
            out[i].frame = skim_macos_rect_from_cocoa(s.frame);
            out[i].work_area = skim_macos_rect_from_cocoa(s.visibleFrame);
            out[i].scale = (float)s.backingScaleFactor;
            out[i].is_primary = (i == 0);
            out[i]._pad[0] = 0;
            out[i]._pad[1] = 0;
            out[i]._pad[2] = 0;
        }
        return count;
    }
}

SkimCapabilities skim_os_capabilities(void) {
    return skim_macos_default_capabilities();
}

} /* extern "C" */
