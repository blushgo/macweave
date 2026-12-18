// Standalone offline experiment. From the repository root:
// mkdir -p build
// xcrun clang -O2 -fobjc-arc -Wall -Werror Tools/PreviewDelta.m -framework Foundation -framework CoreGraphics -framework CoreText -framework ImageIO -o build/PreviewDelta
// build/PreviewDelta 12
//
// Each run uses deterministic synthetic pixels. Each receiver starts with the
// same complete JPEG. Columns are means per subsequent update, with 12 bytes
// per changed tile for x/y/w/h (u16) and length (u32). The common packet header,
// rendering the input, network transport, retransmission, display, and periodic
// refresh frames are excluded. Timings are serial wall time, not a frame rate.
// This compares two static preview strategies. Neither path encodes live HEVC.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#include <time.h>

enum { Tile = 256 };
typedef struct {
    size_t bytes, pixels, blocks;
    double scan, encode, decode;
} Cost;

static double ms(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e6;
}
static void check(BOOL ok) {
    if (!ok) {
        fputs("PreviewDelta: image creation, codec or reconstruction check failed.\n", stderr);
        exit(1);
    }
}
static CGContextRef canvas(size_t width, size_t height) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, width, height, 8, width * 4, rgb,
                                          kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(rgb);
    check(c != NULL);
    return c;
}
static void drawText(CGContextRef c, CGFloat x, CGFloat y, NSString *s, NSDictionary *attrs) {
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:s attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGContextSetTextPosition(c, x, y);
    CTLineDraw(line, c);
    CFRelease(line);
}
static void render(CGContextRef c, int scene, int step) {
    int width = (int)CGBitmapContextGetWidth(c), height = (int)CGBitmapContextGetHeight(c);
    if (scene == 3) {
        // Full-field moving gradients and textured bands. No camera or video input.
        uint32_t *out = CGBitmapContextGetData(c);
        for (int y = 0; y < height; ++y)
            for (int x = 0; x < width; ++x) {
                unsigned u = x + 17 * step, v = y + 11 * step;
                unsigned texture = (((u * u + 2 * v * v) >> 11) ^ ((u + v) >> 2)) & 31;
                unsigned r = ((u >> 2) + texture) & 255;
                unsigned g = ((v >> 3) + texture) & 255;
                unsigned b = (((u + v) >> 4) + texture) & 255;
                *out++ = 0xff000000 | (r << 16) | (g << 8) | b;
            }
        return;
    }
    CGContextSetRGBFillColor(c, .975, .98, .99, 1);
    CGContextFillRect(c, CGRectMake(0, 0, width, height));
    CTFontRef font = CTFontCreateWithName(CFSTR("Menlo"), 24, NULL);
    NSDictionary *attrs = @{(__bridge NSString *)kCTFontAttributeName : (__bridge id)font,
                            (__bridge NSString *)kCTForegroundColorFromContextAttributeName : @YES};
    CGContextSetRGBFillColor(c, .1, .19, .27, 1);
    // Contrast a one-glyph edit, a full line advance and smooth scrolling.
    int offset = scene == 1 ? step * 39 : scene == 2 ? step * 17 : 0;
    for (int y = 30 - offset % 39, i = offset / 39; y < height + 30; y += 39, ++i) {
        for (int x = 34; x < width; x += 1460) {
            NSString *line = [NSString stringWithFormat:
                @"%04d     let sample_%04d = transform(buffer[%05d], width, height)   // computed tile %08x",
                i, i, i * 7, (unsigned)i * 2654435761U];
            if (scene == 0 && i == 11 && x == 34)
                line = [NSString stringWithFormat:@"0011     let text = \"%c\"", 'a' + step % 26];
            drawText(c, x, y, line, attrs);
        }
    }
    CFRelease(font);
}

// Compare original pixels, not JPEG bytes. Stop at the first different row.
static BOOL dirty(CGContextRef a, CGContextRef b, CGRect rect) {
    size_t stride = CGBitmapContextGetBytesPerRow(a);
    size_t offset = rect.origin.y * stride + rect.origin.x * 4;
    const uint8_t *p = CGBitmapContextGetData(a), *q = CGBitmapContextGetData(b);
    for (int y = 0; y < rect.size.height; ++y, offset += stride)
        if (memcmp(p + offset, q + offset, rect.size.width * 4))
            return YES;
    return NO;
}

static void roundTrip(CGImageRef frame, CGRect rect, BOOL tile, CGContextRef receiver, Cost *cost) {
    @autoreleasepool {
        double t = ms();
        CGImageRef image = tile ? CGImageCreateWithImageInRect(frame, rect) : CGImageRetain(frame);
        check(image != NULL);
        NSMutableData *data = [NSMutableData data];
        CGImageDestinationRef dst = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                      CFSTR("public.jpeg"), 1, NULL);
        check(dst != NULL);
        NSDictionary *quality = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality : @0.90};
        CGImageDestinationAddImage(dst, image, (__bridge CFDictionaryRef)quality);
        check(CGImageDestinationFinalize(dst));
        CFRelease(dst);
        CGImageRelease(image);
        cost->encode += ms() - t;
        cost->bytes += data.length + (tile ? 12 : 0);
        cost->pixels += rect.size.width * rect.size.height;
        cost->blocks++;
        t = ms();
        CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
        check(src != NULL);
        CGImageRef decoded = CGImageSourceCreateImageAtIndex(src, 0, NULL);
        check(decoded != NULL);
        // CGImage cropping counts from the top. CGContext drawing counts from the bottom.
        rect.origin.y = CGBitmapContextGetHeight(receiver) - CGRectGetMaxY(rect);
        CGContextDrawImage(receiver, rect, decoded); // Force decode and composite.
        CGImageRelease(decoded);
        CFRelease(src);
        cost->decode += ms() - t;
    }
}

static double errorRGB(CGContextRef a, CGContextRef b, size_t count) {
    const uint8_t *p = CGBitmapContextGetData(a), *q = CGBitmapContextGetData(b);
    uint64_t sum = 0;
    for (size_t i = 0; i < count; ++i)
        for (int j = 0; j < 3; ++j)
            sum += abs(p[4 * i + j] - q[4 * i + j]);
    return (double)sum / (count * 3);
}

static void benchmark(int width, int height, int scene, int steps) {
    CGContextRef a = canvas(width, height), b = canvas(width, height);
    CGContextRef whole = canvas(width, height), patches = canvas(width, height);
    CGRect bounds = CGRectMake(0, 0, width, height);
    Cost full = {0}, delta = {0};
    render(a, scene, 0);
    CGImageRef base = CGBitmapContextCreateImage(a);
    roundTrip(base, bounds, NO, whole, &full);
    roundTrip(base, bounds, NO, patches, &delta);
    CGImageRelease(base);
    full = delta = (Cost){0};
    for (int step = 1; step <= steps; ++step) {
        @autoreleasepool {
            render(b, scene, step);
            CGImageRef image = CGBitmapContextCreateImage(b);
            // Alternate order to distribute warm-cache effects.
            if (step % 2)
                roundTrip(image, bounds, NO, whole, &full);
            for (int y = 0; y < height; y += Tile) {
                for (int x = 0; x < width; x += Tile) {
                    CGRect rect = CGRectMake(x, y, MIN(Tile, width - x), MIN(Tile, height - y));
                    double t = ms();
                    BOOL changed = dirty(a, b, rect);
                    delta.scan += ms() - t;
                    if (changed)
                        roundTrip(image, rect, YES, patches, &delta);
                }
            }
            if (!(step % 2))
                roundTrip(image, bounds, NO, whole, &full);
            CGImageRelease(image);
            CGContextRef tmp = a;
            a = b;
            b = tmp;
        }
    }
    double error = errorRGB(whole, patches, width * height);
    check(error < 3 && delta.blocks > 0 && delta.pixels <= full.pixels);
    if (scene == 0)
        check(delta.pixels < full.pixels / 10);
    if (scene == 3)
        check(delta.pixels == full.pixels);
    const char *names[] = {"edit", "line39", "scroll17", "motion"};
    printf("%dx%d\t%s\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.3f\n",
           width, height, names[scene], full.bytes / 1024. / steps, delta.bytes / 1024. / steps,
           100. * delta.bytes / full.bytes, (double)delta.blocks / steps, 100. * delta.pixels / full.pixels,
           delta.scan / steps, full.encode / steps, delta.encode / steps, full.decode / steps, delta.decode / steps,
           (full.encode + full.decode) / steps, (delta.scan + delta.encode + delta.decode) / steps, error);
    fflush(stdout);
    CGContextRelease(a);
    CGContextRelease(b);
    CGContextRelease(whole);
    CGContextRelease(patches);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int steps = argc > 1 ? atoi(argv[1]) : 12;
        if (steps < 1 || steps > 120 || argc > 2)
            return 2;
        printf("JPEG=0.90 tile=%d updates=%d warmup=one-full-frame\n", Tile, steps);
        puts("size\tscene\tfull_KiB\ttile_KiB\tbytes_pct\ttiles\tpixel_pct\tscan_ms\tfull_enc\ttile_enc\tfull_dec\ttile_dec\tfull_ms\ttile_ms\tfinal_RGB_MAE");
        for (int scene = 0; scene < 4; ++scene) {
            benchmark(2560, 1600, scene, steps);
            benchmark(5120, 2880, scene, steps);
        }
    }
    return 0;
}
