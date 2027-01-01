// jinsb_stubs.m - minimal stubs for the parts of jinsb we did not port (sources UI, fonts/keyboard/cylinder options).
#import <UIKit/UIKit.h>
#import "Sources.h"
#import "Prefs.h"

NSString *const SourcesChanged = @"SourcesChanged";
NSString *const kDefaultSourceURL = @"";

NSArray<NSDictionary *> *sources_installed(void) { return @[]; }
NSDictionary *sources_installed_package(NSString *identifier) { return nil; }

// Prefs schema + defaults for the Mr-P0tat00 IconRadius script (local.iconradius).
NSArray<NSDictionary *> *sources_prefs_schema(NSString *identifier) {
    if (![identifier isEqualToString:@"local.iconradius"]) return nil;
    return @[
        @{ @"key": @"enabled", @"title": @"Enabled", @"kind": @(PrefSwitch), @"default": @YES },
        @{ @"key": @"radiusPct", @"title": @"Corner radius % (50 = circle)", @"kind": @(PrefSlider),
           @"default": @50, @"min": @0, @"max": @50, @"step": @2 },
        @{ @"key": @"continuous", @"title": @"Continuous squircle curve", @"kind": @(PrefSwitch), @"default": @NO },
        @{ @"key": @"borderWidth", @"title": @"Border width", @"kind": @(PrefSlider),
           @"default": @0, @"min": @0, @"max": @4, @"step": @0.5 },
        @{ @"key": @"borderColor", @"title": @"Border color", @"kind": @(PrefChoice), @"default": @"White",
           @"options": @[@"White", @"Black", @"Accent Blue", @"Gold", @"Red"] },
        @{ @"key": @"applyFolders", @"title": @"Round folder icons too", @"kind": @(PrefSwitch), @"default": @YES },
    ];
}

NSArray<NSString *> *jinsb_font_options(void) { return @[@"None"]; }
NSArray<NSString *> *jinsb_keyboard_pictures(void) { return @[@"None"]; }
NSArray<NSString *> *jinsb_cylinder_options(void) { return @[@"Cube"]; }
