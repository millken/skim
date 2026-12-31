/**
 * skim_macos_internal.h - Internal shared declarations for the macOS backend.
 *
 * Built with Objective-C++ (-fobjc-arc -std=c++17).
 * All public C ABI symbols are declared in ../skim_abi.h.
 */

#ifndef SKIM_MACOS_INTERNAL_H
#define SKIM_MACOS_INTERNAL_H

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

#include "skim_abi.h"

#include <vector>

/* ============================================================================
 * App & coordinate helpers (implemented in app.mm)
 * ========================================================================= */

bool skim_macos_is_accessory(void);

/// Primary screen height in logical points (0 if no screens are available).
CGFloat skim_macos_primary_screen_height(void);

/// Convert skim top-left Y-down screen rect to AppKit bottom-left Y-up rect.
NSRect skim_macos_rect_to_cocoa(SkimRect r);

/// Convert AppKit bottom-left Y-up screen rect to skim top-left Y-down rect.
SkimRect skim_macos_rect_from_cocoa(NSRect r);

/// Default macOS platform capability flags.
SkimCapabilities skim_macos_default_capabilities(void);

/* ============================================================================
 * Image wrapper (implemented in image.mm)
 * ========================================================================= */

struct SkimImageImpl {
    CGImageRef cgImage;
    uint32_t width;
    uint32_t height;
};

static inline SkimImageImpl* skim_image_unwrap(SkimImage img) {
    return static_cast<SkimImageImpl*>(img);
}

/* ============================================================================
 * DrawContext wrapper (implemented in draw.mm)
 * ========================================================================= */

struct SkimGState {
    float fillR, fillG, fillB, fillA;
    float strokeR, strokeG, strokeB, strokeA;
    float lineWidth;
    uint8_t lineCap;
    uint8_t lineJoin;
    CGFloat dashPattern[16];
    uint32_t dashCount;
    CGFloat dashOffset;
    CTFontRef font;
    float textR, textG, textB, textA;
    uint8_t hAlign;
    uint8_t vAlign;
    uint8_t imageFilter;
};

@interface SkimDrawContext : NSObject {
@public
    CGContextRef cg;
    BOOL valid;
    CGFloat width;
    CGFloat height;
    SkimRect dirtyRect;
    std::vector<SkimGState> stack;
}
@end

void skim_draw_ctx_begin(SkimDrawContext* dc, CGContextRef cg, CGFloat width, CGFloat height, NSRect dirtyRect);
void skim_draw_ctx_end(SkimDrawContext* dc);
SkimDrawContext* skim_draw_ctx_validate(SkimDrawCtx dc);

#endif /* SKIM_MACOS_INTERNAL_H */
