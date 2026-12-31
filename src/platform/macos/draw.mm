/**
 * draw.mm - macOS CoreGraphics + CoreText immediate-mode DrawContext backend.
 *
 * Implements every skim_os_draw_* symbol declared in src/platform/skim_abi.h.
 * Valid only inside drawRect: (guarded by SkimDrawContext->valid).
 */

#include "skim_macos_internal.h"

#include <algorithm>
#include <assert.h>
#include <cmath>
#include <new>

/* ============================================================================
 * SkimDrawContext lifecycle & graphics state stack
 * ========================================================================= */

static void skim_gstate_release(SkimGState& s) {
    if (s.font) {
        CFRelease(s.font);
        s.font = NULL;
    }
}

static SkimGState skim_gstate_default(void) {
    SkimGState s;
    s.fillR = 0.0f;   s.fillG = 0.0f;   s.fillB = 0.0f;   s.fillA = 1.0f;
    s.strokeR = 0.0f; s.strokeG = 0.0f; s.strokeB = 0.0f; s.strokeA = 1.0f;
    s.lineWidth = 1.0f;
    s.lineCap = SKIM_LINE_CAP_BUTT;
    s.lineJoin = SKIM_LINE_JOIN_MITER;
    memset(s.dashPattern, 0, sizeof(s.dashPattern));
    s.dashCount = 0;
    s.dashOffset = 0.0;
    s.font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 13.0, NULL);
    s.textR = 0.0f;   s.textG = 0.0f;   s.textB = 0.0f;   s.textA = 1.0f;
    s.hAlign = SKIM_ALIGN_LEFT;
    s.vAlign = SKIM_ALIGN_TOP;
    s.imageFilter = SKIM_IMAGE_FILTER_LINEAR;
    return s;
}

static void skim_clear_stack(SkimDrawContext* dc) {
    for (SkimGState& s : dc->stack) {
        skim_gstate_release(s);
    }
    dc->stack.clear();
}

@implementation SkimDrawContext

- (void)dealloc {
    skim_clear_stack(self);
}

@end

void skim_draw_ctx_begin(SkimDrawContext* dc, CGContextRef cg, CGFloat width, CGFloat height, NSRect dirtyRect) {
    skim_clear_stack(dc);
    dc->cg = cg;
    dc->width = width;
    dc->height = height;
    dc->dirtyRect.x = (float)dirtyRect.origin.x;
    dc->dirtyRect.y = (float)dirtyRect.origin.y;
    dc->dirtyRect.w = (float)dirtyRect.size.width;
    dc->dirtyRect.h = (float)dirtyRect.size.height;
    dc->valid = YES;

    SkimGState initial = skim_gstate_default();
    dc->stack.push_back(initial);

    CGContextSetRGBFillColor(cg, initial.fillR, initial.fillG, initial.fillB, initial.fillA);
    CGContextSetRGBStrokeColor(cg, initial.strokeR, initial.strokeG, initial.strokeB, initial.strokeA);
    CGContextSetLineWidth(cg, initial.lineWidth);
    CGContextSetLineCap(cg, kCGLineCapButt);
    CGContextSetLineJoin(cg, kCGLineJoinMiter);
    CGContextSetLineDash(cg, 0.0, NULL, 0);
    CGContextSetInterpolationQuality(cg, kCGInterpolationHigh);
}

void skim_draw_ctx_end(SkimDrawContext* dc) {
    // Unwind any unbalanced save() calls so the caller's CGContext stack stays clean.
    while (dc->stack.size() > 1) {
        skim_gstate_release(dc->stack.back());
        dc->stack.pop_back();
        if (dc->cg) {
            CGContextRestoreGState(dc->cg);
        }
    }
    dc->valid = NO;
    dc->cg = NULL;
    skim_clear_stack(dc);
}

SkimDrawContext* skim_draw_ctx_validate(SkimDrawCtx dc) {
    SkimDrawContext* c = dc ? (__bridge SkimDrawContext*)dc : nil;
    if (!c || !c->valid || !c->cg || c->stack.empty()) {
        assert(c != nil && c->valid && "SkimDrawCtx used outside on_draw callback");
        return nil;
    }
    return c;
}

static inline SkimGState& skim_cur_state(SkimDrawContext* c) {
    return c->stack.back();
}

/* ============================================================================
 * Helpers
 * ========================================================================= */

static CGPathRef skim_create_rounded_rect_path(float x, float y, float w, float h, float radius) {
    CGRect rect = CGRectMake(x, y, w, h);
    if (w <= 0.0f || h <= 0.0f) {
        return CGPathCreateWithRect(rect, NULL);
    }
    float r = std::max(0.0f, std::min(radius, std::min(w, h) * 0.5f));
    if (r <= 0.0f) {
        return CGPathCreateWithRect(rect, NULL);
    }
    return CGPathCreateWithRoundedRect(rect, r, r, NULL);
}

static CTLineRef skim_create_ctline(CTFontRef font, const char* str, float r, float g, float b, float a) {
    if (!font || !str) return NULL;
    CFStringRef s = CFStringCreateWithCString(NULL, str, kCFStringEncodingUTF8);
    if (!s) return NULL;

    CGColorRef color = CGColorCreateGenericRGB(r, g, b, a);
    if (!color) {
        CFRelease(s);
        return NULL;
    }

    CFStringRef keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    CFTypeRef vals[2] = { font, color };
    CFDictionaryRef attrs = CFDictionaryCreate(
        NULL,
        (const void**)keys,
        (const void**)vals,
        2,
        &kCFTypeDictionaryKeyCallBacks,
        &kCFTypeDictionaryValueCallBacks
    );

    CTLineRef line = NULL;
    if (attrs) {
        CFAttributedStringRef as = CFAttributedStringCreate(NULL, s, attrs);
        if (as) {
            line = CTLineCreateWithAttributedString(as);
            CFRelease(as);
        }
        CFRelease(attrs);
    }

    CGColorRelease(color);
    CFRelease(s);
    return line;
}

/* ============================================================================
 * C ABI implementation
 * ========================================================================= */

extern "C" {

float skim_os_draw_get_width(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    return c ? (float)c->width : 0.0f;
}

float skim_os_draw_get_height(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    return c ? (float)c->height : 0.0f;
}

SkimRect skim_os_draw_dirty_rect(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) {
        SkimRect empty = { 0, 0, 0, 0 };
        return empty;
    }
    return c->dirtyRect;
}

void skim_os_draw_clear_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextClearRect(c->cg, CGRectMake(x, y, w, h));
}

/* ---- Fill ---- */

void skim_os_draw_fill_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    SkimGState& s = skim_cur_state(c);
    s.fillR = r; s.fillG = g; s.fillB = b; s.fillA = a;
    CGContextSetRGBFillColor(c->cg, r, g, b, a);
}

void skim_os_draw_fill_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextFillRect(c->cg, CGRectMake(x, y, w, h));
}

void skim_os_draw_fill_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextFillEllipseInRect(c->cg, CGRectMake(cx - radius, cy - radius, radius * 2.0f, radius * 2.0f));
}

void skim_os_draw_fill_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextFillEllipseInRect(c->cg, CGRectMake(cx - rx, cy - ry, rx * 2.0f, ry * 2.0f));
}

void skim_os_draw_fill_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGPathRef path = skim_create_rounded_rect_path(x, y, w, h, radius);
    if (!path) return;
    CGContextBeginPath(c->cg);
    CGContextAddPath(c->cg, path);
    CGContextFillPath(c->cg);
    CGPathRelease(path);
}

void skim_os_draw_shadow_round_rect(
    SkimDrawCtx dc,
    float x,
    float y,
    float w,
    float h,
    float radius,
    float blur,
    float offset_x,
    float offset_y,
    float r,
    float g,
    float b,
    float a
) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c || w <= 0.0f || h <= 0.0f || a <= 0.0f) return;

    float bl = std::max(0.0f, std::min(blur, 64.0f));
    if (bl <= 0.5f) {
        CGPathRef path = skim_create_rounded_rect_path(x + offset_x, y + offset_y, w, h, radius);
        if (!path) return;
        CGContextSaveGState(c->cg);
        CGContextSetRGBFillColor(c->cg, r, g, b, a);
        CGContextBeginPath(c->cg);
        CGContextAddPath(c->cg, path);
        CGContextFillPath(c->cg);
        CGContextRestoreGState(c->cg);
        CGPathRelease(path);
        return;
    }

    // Draw the caster strictly outside the active context/clip bounds and offset
    // the shadow back into place so only the native CoreGraphics Gaussian shadow
    // renders behind the rounded rect (avoiding visible ghost casters on wide/fullscreen windows).
    // Negate offset_y because CGContextSetShadowWithColor uses unflipped Y.
    float pad = std::ceil(bl * 3.0f) + 4.0f;
    float maxRight = (float)c->width;
    CGRect clipBounds = CGContextGetClipBoundingBox(c->cg);
    if (!CGRectIsNull(clipBounds) && !CGRectIsInfinite(clipBounds)) {
        maxRight = std::max(maxRight, (float)CGRectGetMaxX(clipBounds));
    }
    float shift = std::max(w, maxRight - x) + pad * 2.0f + 1024.0f;
    CGPathRef path = skim_create_rounded_rect_path(x + shift, y, w, h, radius);
    if (!path) return;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[4] = { r, g, b, a };
    CGColorRef shadowColor = cs ? CGColorCreate(cs, comps) : NULL;
    if (cs) CGColorSpaceRelease(cs);

    if (shadowColor) {
        CGContextSaveGState(c->cg);
        CGContextSetShadowWithColor(c->cg, CGSizeMake(offset_x - shift, -offset_y), bl, shadowColor);
        CGContextSetRGBFillColor(c->cg, 1.0, 1.0, 1.0, 1.0);
        CGContextBeginPath(c->cg);
        CGContextAddPath(c->cg, path);
        CGContextFillPath(c->cg);
        CGContextRestoreGState(c->cg);
        CGColorRelease(shadowColor);
    }
    CGPathRelease(path);
}

/* ---- Stroke ---- */

void skim_os_draw_stroke_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    SkimGState& s = skim_cur_state(c);
    s.strokeR = r; s.strokeG = g; s.strokeB = b; s.strokeA = a;
    CGContextSetRGBStrokeColor(c->cg, r, g, b, a);
}

void skim_os_draw_line_width(SkimDrawCtx dc, float width) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    skim_cur_state(c).lineWidth = width;
    CGContextSetLineWidth(c->cg, width);
}

void skim_os_draw_line_cap(SkimDrawCtx dc, uint8_t cap) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    skim_cur_state(c).lineCap = cap;
    CGLineCap cgCap = kCGLineCapButt;
    if (cap == SKIM_LINE_CAP_ROUND) cgCap = kCGLineCapRound;
    else if (cap == SKIM_LINE_CAP_SQUARE) cgCap = kCGLineCapSquare;
    CGContextSetLineCap(c->cg, cgCap);
}

void skim_os_draw_line_join(SkimDrawCtx dc, uint8_t join) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    skim_cur_state(c).lineJoin = join;
    CGLineJoin cgJoin = kCGLineJoinMiter;
    if (join == SKIM_LINE_JOIN_ROUND) cgJoin = kCGLineJoinRound;
    else if (join == SKIM_LINE_JOIN_BEVEL) cgJoin = kCGLineJoinBevel;
    CGContextSetLineJoin(c->cg, cgJoin);
}

void skim_os_draw_line_dash(SkimDrawCtx dc, const float* dashes, uint32_t count, float offset) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    SkimGState& s = skim_cur_state(c);
    if (!dashes || count == 0) {
        s.dashCount = 0;
        s.dashOffset = 0.0;
        CGContextSetLineDash(c->cg, 0.0, NULL, 0);
        return;
    }
    uint32_t n = std::min<uint32_t>(count, 16);
    for (uint32_t i = 0; i < n; i++) {
        s.dashPattern[i] = dashes[i] > 0.0f ? (CGFloat)dashes[i] : 0.0;
    }
    s.dashCount = n;
    s.dashOffset = (CGFloat)offset;
    CGContextSetLineDash(c->cg, s.dashOffset, s.dashPattern, (size_t)n);
}

void skim_os_draw_stroke_line(SkimDrawCtx dc, float x0, float y0, float x1, float y1) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextBeginPath(c->cg);
    CGContextMoveToPoint(c->cg, x0, y0);
    CGContextAddLineToPoint(c->cg, x1, y1);
    CGContextStrokePath(c->cg);
}

void skim_os_draw_stroke_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextStrokeRect(c->cg, CGRectMake(x, y, w, h));
}

void skim_os_draw_stroke_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextStrokeEllipseInRect(c->cg, CGRectMake(cx - radius, cy - radius, radius * 2.0f, radius * 2.0f));
}

void skim_os_draw_stroke_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextStrokeEllipseInRect(c->cg, CGRectMake(cx - rx, cy - ry, rx * 2.0f, ry * 2.0f));
}

void skim_os_draw_stroke_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGPathRef path = skim_create_rounded_rect_path(x, y, w, h, radius);
    if (!path) return;
    CGContextBeginPath(c->cg);
    CGContextAddPath(c->cg, path);
    CGContextStrokePath(c->cg);
    CGPathRelease(path);
}

/* ---- Path ---- */

void skim_os_draw_path_begin(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextBeginPath(c->cg);
}

void skim_os_draw_path_move_to(SkimDrawCtx dc, float x, float y) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextMoveToPoint(c->cg, x, y);
}

void skim_os_draw_path_line_to(SkimDrawCtx dc, float x, float y) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextAddLineToPoint(c->cg, x, y);
}

void skim_os_draw_path_curve_to(SkimDrawCtx dc, float cx1, float cy1, float cx2, float cy2, float x, float y) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextAddCurveToPoint(c->cg, cx1, cy1, cx2, cy2, x, y);
}

void skim_os_draw_path_close(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextClosePath(c->cg);
}

void skim_os_draw_path_fill(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextFillPath(c->cg);
}

void skim_os_draw_path_stroke(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextStrokePath(c->cg);
}

void skim_os_draw_path_fill_stroke(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextDrawPath(c->cg, kCGPathFillStroke);
}

/* ---- Graphics state / transforms / clip ---- */

void skim_os_draw_save(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextSaveGState(c->cg);
    SkimGState copy = skim_cur_state(c);
    if (copy.font) {
        CFRetain(copy.font);
    }
    c->stack.push_back(copy);
}

void skim_os_draw_restore(SkimDrawCtx dc) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    if (c->stack.size() <= 1) return;
    skim_gstate_release(c->stack.back());
    c->stack.pop_back();
    CGContextRestoreGState(c->cg);
}

void skim_os_draw_translate(SkimDrawCtx dc, float tx, float ty) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextTranslateCTM(c->cg, tx, ty);
}

void skim_os_draw_scale(SkimDrawCtx dc, float sx, float sy) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextScaleCTM(c->cg, sx, sy);
}

void skim_os_draw_rotate(SkimDrawCtx dc, float radians) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextRotateCTM(c->cg, radians);
}

void skim_os_draw_clip_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    CGContextClipToRect(c->cg, CGRectMake(x, y, w, h));
}

void skim_os_draw_clip_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    if (w <= 0.0f || h <= 0.0f) {
        CGContextClipToRect(c->cg, CGRectMake(x, y, 0.0, 0.0));
        return;
    }
    CGPathRef path = skim_create_rounded_rect_path(x, y, w, h, radius);
    if (!path) return;
    CGContextBeginPath(c->cg);
    CGContextAddPath(c->cg, path);
    CGContextClip(c->cg);
    CGPathRelease(path);
}

/* ---- Linear gradient ---- */

void skim_os_draw_fill_linear_gradient(
    SkimDrawCtx dc,
    float x0,
    float y0,
    float x1,
    float y1,
    const float* comps,
    const float* stops,
    uint32_t n
) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c || !comps || n == 0) return;

    uint32_t count = n > 16 ? 16 : n;
    CGFloat cgComps[16 * 4];
    CGFloat cgStops[16];

    if (count == 1) {
        for (uint32_t k = 0; k < 4; ++k) {
            cgComps[k] = comps[k];
            cgComps[4 + k] = comps[k];
        }
        cgStops[0] = 0.0;
        cgStops[1] = 1.0;
        count = 2;
    } else {
        for (uint32_t i = 0; i < count * 4; ++i) {
            cgComps[i] = comps[i];
        }
        for (uint32_t i = 0; i < count; ++i) {
            cgStops[i] = stops ? (CGFloat)stops[i] : (CGFloat)i / (CGFloat)(count - 1);
        }
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return;
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, cgComps, cgStops, count);
    if (grad) {
        CGContextDrawLinearGradient(
            c->cg,
            grad,
            CGPointMake(x0, y0),
            CGPointMake(x1, y1),
            kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation
        );
        CGGradientRelease(grad);
    }
    CGColorSpaceRelease(cs);
}

/* ---- Text ---- */

void skim_os_draw_font(SkimDrawCtx dc, const char* family, float size) {
    skim_os_draw_font_styled(dc, family, size, 0);
}

void skim_os_draw_font_styled(SkimDrawCtx dc, const char* family, float size, uint8_t style_flags) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    SkimGState& s = skim_cur_state(c);
    if (s.font) {
        CFRelease(s.font);
        s.font = NULL;
    }

    float ptSize = size > 0.0f ? size : 13.0f;
    CTFontRef base = NULL;
    if (family && family[0] != '\0') {
        CFStringRef fam = CFStringCreateWithCString(NULL, family, kCFStringEncodingUTF8);
        if (fam) {
            base = CTFontCreateWithName(fam, ptSize, NULL);
            CFRelease(fam);
        }
    }
    if (!base) {
        base = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, ptSize, NULL);
    }
    if (base && style_flags != 0) {
        CTFontSymbolicTraits traits = 0;
        if (style_flags & SKIM_FONT_STYLE_BOLD) traits |= kCTFontTraitBold;
        if (style_flags & SKIM_FONT_STYLE_ITALIC) traits |= kCTFontTraitItalic;
        CTFontRef styled = CTFontCreateCopyWithSymbolicTraits(base, 0.0, NULL, traits, traits);
        if (!styled && (traits & kCTFontTraitBold) && (traits & kCTFontTraitItalic)) {
            styled = CTFontCreateCopyWithSymbolicTraits(base, 0.0, NULL, kCTFontTraitBold, kCTFontTraitBold);
        }
        if (styled) {
            CFRelease(base);
            base = styled;
        }
    }
    s.font = base;
}

void skim_os_draw_text_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    SkimGState& s = skim_cur_state(c);
    s.textR = r; s.textG = g; s.textB = b; s.textA = a;
}

void skim_os_draw_text_align(SkimDrawCtx dc, uint8_t h_align, uint8_t v_align) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    SkimGState& s = skim_cur_state(c);
    s.hAlign = h_align;
    s.vAlign = v_align;
}

void skim_os_draw_text(SkimDrawCtx dc, const char* str, float x, float y) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c || !str || str[0] == '\0') return;
    SkimGState& s = skim_cur_state(c);
    if (!s.font) return;

    CTLineRef line = skim_create_ctline(s.font, str, s.textR, s.textG, s.textB, s.textA);
    if (!line) return;

    CGFloat ascent = 0, descent = 0, leading = 0;
    double tw = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);

    CGFloat ax = x;
    CGFloat ay = y;
    if (s.hAlign == SKIM_ALIGN_CENTER) {
        ax -= (CGFloat)(tw * 0.5);
    } else if (s.hAlign == SKIM_ALIGN_RIGHT) {
        ax -= (CGFloat)tw;
    }

    if (s.vAlign == SKIM_ALIGN_CENTER) {
        ay += (ascent - descent) * 0.5;
    } else if (s.vAlign == SKIM_ALIGN_BOTTOM) {
        ay -= descent;
    } else {
        ay += ascent;
    }

    // Flip locally around the baseline so CoreText glyphs render upright in SkimView (isFlipped = YES).
    CGContextSaveGState(c->cg);
    CGContextTranslateCTM(c->cg, ax, ay);
    CGContextScaleCTM(c->cg, 1.0, -1.0);
    CGContextSetTextMatrix(c->cg, CGAffineTransformIdentity);
    CGContextSetTextPosition(c->cg, 0, 0);
    CTLineDraw(line, c->cg);
    CGContextRestoreGState(c->cg);

    CFRelease(line);
}

SkimTextMetrics skim_os_draw_measure_text(SkimDrawCtx dc, const char* str) {
    SkimTextMetrics out = { 0, 0, 0, 0 };
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return out;
    SkimGState& s = skim_cur_state(c);
    if (!s.font) return out;

    if (!str || str[0] == '\0') {
        CGFloat ascent = CTFontGetAscent(s.font);
        CGFloat descent = CTFontGetDescent(s.font);
        out.ascent = (float)ascent;
        out.descent = (float)descent;
        out.height = (float)(ascent + descent);
        return out;
    }

    CTLineRef line = skim_create_ctline(s.font, str, s.textR, s.textG, s.textB, s.textA);
    if (!line) return out;

    CGFloat ascent = 0, descent = 0, leading = 0;
    double tw = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
    CFRelease(line);

    out.width = (float)tw;
    out.ascent = (float)ascent;
    out.descent = (float)descent;
    out.height = (float)(ascent + descent);
    return out;
}

/* ---- Image ---- */

void skim_os_draw_image_filter(SkimDrawCtx dc, uint8_t filter) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    if (!c) return;
    uint8_t norm = (filter == SKIM_IMAGE_FILTER_NEAREST)
        ? SKIM_IMAGE_FILTER_NEAREST
        : SKIM_IMAGE_FILTER_LINEAR;
    skim_cur_state(c).imageFilter = norm;
    CGContextSetInterpolationQuality(
        c->cg,
        norm == SKIM_IMAGE_FILTER_NEAREST ? kCGInterpolationNone : kCGInterpolationHigh
    );
}

void skim_os_draw_image(SkimDrawCtx dc, SkimImage img, float x, float y) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    SkimImageImpl* im = skim_image_unwrap(img);
    if (!c || !im || !im->cgImage) return;

    CGFloat w = (CGFloat)im->width;
    CGFloat h = (CGFloat)im->height;

    CGContextSaveGState(c->cg);
    CGContextTranslateCTM(c->cg, x, y + h);
    CGContextScaleCTM(c->cg, 1.0, -1.0);
    CGContextDrawImage(c->cg, CGRectMake(0, 0, w, h), im->cgImage);
    CGContextRestoreGState(c->cg);
}

void skim_os_draw_image_rect(SkimDrawCtx dc, SkimImage img, SkimRect src, SkimRect dst) {
    SkimDrawContext* c = skim_draw_ctx_validate(dc);
    SkimImageImpl* im = skim_image_unwrap(img);
    if (!c || !im || !im->cgImage) return;
    if (src.w <= 0.0f || src.h <= 0.0f || dst.w <= 0.0f || dst.h <= 0.0f) return;

    // CGImageCreateWithImageInRect uses top-left Y-down pixel coordinates.
    CGRect crop = CGRectMake(src.x, src.y, src.w, src.h);
    CGImageRef sub = CGImageCreateWithImageInRect(im->cgImage, crop);
    if (!sub) return;

    CGContextSaveGState(c->cg);
    CGContextTranslateCTM(c->cg, dst.x, dst.y + dst.h);
    CGContextScaleCTM(c->cg, 1.0, -1.0);
    CGContextDrawImage(c->cg, CGRectMake(0, 0, dst.w, dst.h), sub);
    CGContextRestoreGState(c->cg);

    CGImageRelease(sub);
}

/* ============================================================================
 * Offscreen Surface (CGBitmapContext -> unpremultiplied RGBA8)
 * ========================================================================= */

struct SkimSurfaceImpl {
    CGContextRef cg;
    SkimDrawContext* dc;
    uint32_t logicalW;
    uint32_t logicalH;
    uint32_t physW;
    uint32_t physH;
    float scale;
};

static uint32_t skim_macos_calc_phys(uint32_t logical, float scale) {
    int32_t p = static_cast<int32_t>(std::lround(static_cast<double>(logical) * static_cast<double>(scale)));
    return p > 0 ? static_cast<uint32_t>(p) : 1u;
}

SkimSurface skim_os_surface_create(uint32_t logical_w, uint32_t logical_h, float scale) {
    if (logical_w == 0 || logical_h == 0) return NULL;
    float s = scale > 0.0f ? scale : 1.0f;
    uint32_t physW = skim_macos_calc_phys(logical_w, s);
    uint32_t physH = skim_macos_calc_phys(logical_h, s);
    size_t rowBytes = static_cast<size_t>(physW) * 4u;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return NULL;

    CGBitmapInfo bitmapInfo =
        static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast) |
        static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Big);

    CGContextRef cg = CGBitmapContextCreate(NULL, physW, physH, 8, rowBytes, cs, bitmapInfo);
    CGColorSpaceRelease(cs);
    if (!cg) return NULL;

    SkimDrawContext* dc = [[SkimDrawContext alloc] init];
    if (!dc) {
        CGContextRelease(cg);
        return NULL;
    }

    SkimSurfaceImpl* impl = new (std::nothrow) SkimSurfaceImpl();
    if (!impl) {
        CGContextRelease(cg);
        return NULL;
    }
    impl->cg = cg;
    impl->dc = dc;
    impl->logicalW = logical_w;
    impl->logicalH = logical_h;
    impl->physW = physW;
    impl->physH = physH;
    impl->scale = s;
    return impl;
}

SkimDrawCtx skim_os_surface_begin_draw(SkimSurface surface) {
    SkimSurfaceImpl* impl = static_cast<SkimSurfaceImpl*>(surface);
    if (!impl || !impl->cg || !impl->dc) return NULL;

    CGContextSaveGState(impl->cg);
    CGContextTranslateCTM(impl->cg, 0.0, static_cast<CGFloat>(impl->physH));
    CGContextScaleCTM(impl->cg, static_cast<CGFloat>(impl->scale), -static_cast<CGFloat>(impl->scale));

    NSRect dirty = NSMakeRect(0, 0, impl->logicalW, impl->logicalH);
    skim_draw_ctx_begin(impl->dc, impl->cg, impl->logicalW, impl->logicalH, dirty);
    return (__bridge SkimDrawCtx)impl->dc;
}

void skim_os_surface_end_draw(SkimSurface surface) {
    SkimSurfaceImpl* impl = static_cast<SkimSurfaceImpl*>(surface);
    if (!impl || !impl->cg || !impl->dc) return;
    skim_draw_ctx_end(impl->dc);
    CGContextRestoreGState(impl->cg);
    CGContextFlush(impl->cg);
}

bool skim_os_surface_copy_rgba(SkimSurface surface, uint8_t* dst, uint32_t dst_stride) {
    SkimSurfaceImpl* impl = static_cast<SkimSurfaceImpl*>(surface);
    if (!impl || !impl->cg || !dst) return false;
    uint32_t rowBytes = impl->physW * 4u;
    if (dst_stride < rowBytes) return false;

    const uint8_t* data = static_cast<const uint8_t*>(CGBitmapContextGetData(impl->cg));
    size_t srcStride = CGBitmapContextGetBytesPerRow(impl->cg);
    if (!data || srcStride < rowBytes) return false;

    for (uint32_t y = 0; y < impl->physH; ++y) {
        const uint8_t* srow = data + static_cast<size_t>(y) * srcStride;
        uint8_t* drow = dst + static_cast<size_t>(y) * static_cast<size_t>(dst_stride);
        for (uint32_t x = 0; x < impl->physW; ++x) {
            const uint8_t* s = srow + static_cast<size_t>(x) * 4u;
            uint8_t* d = drow + static_cast<size_t>(x) * 4u;
            uint32_t r = s[0], g = s[1], b = s[2], a = s[3];
            if (a == 0u) {
                r = 0u; g = 0u; b = 0u;
            } else if (a < 255u) {
                r = std::min<uint32_t>(255u, (r * 255u + a / 2u) / a);
                g = std::min<uint32_t>(255u, (g * 255u + a / 2u) / a);
                b = std::min<uint32_t>(255u, (b * 255u + a / 2u) / a);
            }
            d[0] = static_cast<uint8_t>(r);
            d[1] = static_cast<uint8_t>(g);
            d[2] = static_cast<uint8_t>(b);
            d[3] = static_cast<uint8_t>(a);
        }
    }
    return true;
}

void skim_os_surface_destroy(SkimSurface surface) {
    SkimSurfaceImpl* impl = static_cast<SkimSurfaceImpl*>(surface);
    if (!impl) return;
    if (impl->dc) {
        skim_draw_ctx_end(impl->dc);
        impl->dc = nil;
    }
    if (impl->cg) {
        CGContextRelease(impl->cg);
        impl->cg = NULL;
    }
    delete impl;
}

} /* extern "C" */
