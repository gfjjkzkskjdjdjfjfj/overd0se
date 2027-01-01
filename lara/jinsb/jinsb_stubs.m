// jinsb_stubs.m - minimal stubs for the parts of jinsb we did not port (sources UI, fonts/keyboard/cylinder options).
#import <UIKit/UIKit.h>
#import "Sources.h"

NSString *const SourcesChanged = @"SourcesChanged";
NSString *const kDefaultSourceURL = @"";

NSArray<NSDictionary *> *sources_installed(void) { return @[]; }
NSDictionary *sources_installed_package(NSString *identifier) { return nil; }
NSArray<NSDictionary *> *sources_prefs_schema(NSString *identifier) { return nil; }

NSArray<NSString *> *jinsb_font_options(void) { return @[@"None"]; }
NSArray<NSString *> *jinsb_keyboard_pictures(void) { return @[@"None"]; }
NSArray<NSString *> *jinsb_cylinder_options(void) { return @[@"Cube"]; }
