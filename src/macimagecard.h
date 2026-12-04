#pragma once

#import <AppKit/AppKit.h>

namespace MacWindowChrome { struct PhotoCard; }

namespace MacImageCard {
NSPanel *show(NSWindow *parent, const MacWindowChrome::PhotoCard &photo);
void dismiss(NSPanel *panel);
void scroll(NSPanel *panel, int distance);
}
