#import "Images.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cstdio>
#include <initializer_list>

static BOOL writeImage(NSURL *url, size_t width, size_t height, UTType *type, NSDictionary *properties) {
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CGContextRef context = CGBitmapContextCreate(nullptr,width,height,8,0,color,kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(color);
    if (!context) return NO;
    CGContextSetRGBFillColor(context,.2,.5,.8,.5);
    CGContextFillRect(context,CGRectMake(0,0,width,height));
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,(__bridge CFStringRef)type.identifier,1,nullptr);
    if (!out) { CGImageRelease(image); return NO; }
    CGImageDestinationAddImage(out,image,(__bridge CFDictionaryRef)properties);
    BOOL success = CGImageDestinationFinalize(out);
    CFRelease(out);
    CGImageRelease(image);
    return success;
}

static int check(BOOL condition,const char *message) {
    printf("%s %s\n",condition ? "PASS" : "FAIL",message);
    return condition ? 0 : 1;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
        if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil]) return 1;
        NSURL *png = [folder URLByAppendingPathComponent:@"2.png"];
        NSURL *line = [folder URLByAppendingPathComponent:@"10.png"];
        NSURL *jpg = [folder URLByAppendingPathComponent:@"1.jpg"];
        NSURL *svg = [folder URLByAppendingPathComponent:@"4.svg"];
        NSURL *gif = [folder URLByAppendingPathComponent:@"5.gif"];
        NSURL *bad = [folder URLByAppendingPathComponent:@"note.txt"];
        NSString *orientation = (__bridge NSString *)kCGImagePropertyOrientation;
        int errors = 0;
        errors += check(writeImage(png,80,40,UTTypePNG,nil) && writeImage(line,4,20000,UTTypePNG,nil)
            && writeImage(jpg,90,30,UTTypeJPEG,@{orientation:@6}),"create PNG, thin PNG and oriented JPEG fixtures");
        [@"<svg xmlns='http://www.w3.org/2000/svg' width='72' height='36'><rect width='36' height='36' fill='red'/></svg>"
            writeToURL:svg atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSData *animation = [[NSData alloc] initWithBase64EncodedString:@"R0lGODlhAgACAIAAAPAAAACqACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAAAgACAAACBARBEAUAIfkEAAoAAAAsAAAAAAIAAgAAAgQMwzAFADs=" options:0];
        [animation writeToURL:gif atomically:YES];
        [@"note" writeToURL:bad atomically:YES encoding:NSUTF8StringEncoding error:nil];
        errors += check(PSCanOpen(folder) && PSCanOpen(svg) && !PSCanOpen(bad),"file and mixed-drop filtering");
        NSArray *catalog = PSImagesInFolder(folder,png,nil);
        errors += check(catalog.count==5 && [[catalog.firstObject lastPathComponent] isEqual:jpg.lastPathComponent] &&
            [[catalog.lastObject lastPathComponent] isEqual:line.lastPathComponent] && [catalog containsObject:png],"natural order and preserved selection");
        PSImage *decoded = PSReadImage(png,0);
        NSRect frame=NSMakeRect(0,0,80,40);
        CGImageRef pixels = [decoded.image CGImageForProposedRect:&frame context:nil hints:nil];
        CFStringRef space = pixels ? CGColorSpaceGetName(CGImageGetColorSpace(pixels)) : nullptr;
        errors += check(decoded && NSEqualSizes(decoded.image.size,NSMakeSize(80,40)) && pixels &&
            CGImageGetAlphaInfo(pixels)!=kCGImageAlphaNone && space && CFEqual(space,kCGColorSpaceDisplayP3),
            "PNG dimensions, transparency and Display P3 preserved");
        PSImage *rotated=PSReadImage(jpg,0);
        errors += check(rotated && NSEqualSizes(rotated.image.size,NSMakeSize(30,90)), "EXIF orientation applied to original");
        errors += check(NSEqualSizes(PSReadImage(svg,36).image.size,NSMakeSize(36,18)), "SVG preview renders natively");
        for (NSUInteger limit : {384U,1600U}) {
            PSImage *image=PSReadImage(line,limit);
            errors += check(image && NSEqualSizes(image.image.size,NSMakeSize(1,limit)), "thin PNG keeps a one-pixel short side");
        }
        PSImage *movie = PSReadImage(gif,0);
        errors += check(movie.frameCount==2 && movie.repeatCount==NSUIntegerMax && [movie frameAtIndex:1] && [movie delayAtIndex:0]>.05,
                        "GIF provides two timed frames and loops");
        errors += check(!PSReadImage(bad,0), "unsupported content fails cleanly");
        NSURL *wbmp = [folder URLByAppendingPathComponent:@"sample.wbmp"];
        const unsigned char wireless[] = {0,0,8,2,0xaa,0x55};
        [[NSData dataWithBytes:wireless length:sizeof(wireless)] writeToURL:wbmp atomically:YES];
        NSURL *xbm = [folder URLByAppendingPathComponent:@"sample.xbm"];
        [@"#define icon_width 8\n#define icon_height 2\nstatic unsigned char icon_bits[] = { 0xaa, 0x55 };"
            writeToURL:xbm atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSURL *xpm = [folder URLByAppendingPathComponent:@"sample.xpm"];
        [@"/* XPM */\nstatic const char *icon[] = {\n\"8 2 2 1\",\n\". c cornflowerblue\",\n\"  c None\",\n\". . . . \",\n\" . . . .\"};"
            writeToURL:xpm atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSURL *pbm = [folder URLByAppendingPathComponent:@"sample.pbm"];
        [@"P1\n# Comment\n8 2\n0 1 0 1 0 1 0 1\n1 0 1 0 1 0 1 0\n"
            writeToURL:pbm atomically:YES encoding:NSUTF8StringEncoding error:nil];
        for (NSURL *legacy in @[wbmp,xbm,xpm,pbm]) {
            errors += check(PSCanOpen(legacy) && NSEqualSizes(PSReadImage(legacy,0).image.size,NSMakeSize(8,2)) &&
                NSEqualSizes(PSReadImage(legacy,4).image.size,NSMakeSize(4,1)),legacy.lastPathComponent.UTF8String);
        }
        NSURL *broken = [folder URLByAppendingPathComponent:@"broken.wbmp"];
        [[NSData dataWithBytes:wireless length:4] writeToURL:broken atomically:YES];
        errors += check(!PSReadImage(broken,384), "truncated WBMP fails cleanly");
        [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        return errors ? 1 : 0;
    }
}
