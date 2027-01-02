// Test-only: keeps `swift test` invisible to the person working on this Mac.
// While the xctest process runs, every NSWindow stays at real alpha 0, ignores the mouse and has no
// open/close animation (checked again each time it is ordered in), status items stay out of the menu
// bar, the process is .prohibited (never active, no Dock icon, never key for the system), it never
// changes the system presentation options, and NSWorkspace opens nothing. Getters return the
// logical values the code set, so assertions and cacheDisplay snapshots stay unchanged; system
// frameworks get the real values. A watchdog asks the window server every 100 ms for a window of
// this process that is really visible; it hides it at once, prints `[headless-tests] VISIBLE` and the
// run exits 1. GOALONG_TESTS_VISIBLE=1 disables it all.
#import "GoalongHeadlessTestSupport.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <pwd.h>
#import <limits.h>
#import <removefile.h>
#import <string.h>
#import <unistd.h>
#import <objc/runtime.h>
#import <objc/message.h>

static const void *kLogicalAlpha = &kLogicalAlpha;
static const void *kLogicalIgnoresMouse = &kLogicalIgnoresMouse;
static NSNumber *logicalPolicy;
static NSNumber *logicalPresentation;

static void headlessLog(NSString *kind, NSString *detail) {
    fprintf(stderr, "[headless-tests] blocked %s: %s\n", kind.UTF8String, detail.UTF8String);
}

// AppKit reads these getters itself (for example to fade a sheet or its parent window in) and
// pushes the result to the window server: system callers must see the real value.
static BOOL calledBySystem(const void *returnAddress) {
    Dl_info info;
    if (!dladdr(returnAddress, &info) || !info.dli_fname) return YES;
    return strncmp(info.dli_fname, "/System/", 8) == 0 || strncmp(info.dli_fname, "/usr/lib/", 9) == 0;
}

static IMP replace(Class cls, SEL sel, id block) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NULL;
    IMP original = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(block);
    if (!class_addMethod(cls, sel, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
    return original;
}

static void runCompletion(void (^completion)(NSRunningApplication *, NSError *)) {
    if (!completion) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        completion(NSRunningApplication.currentApplication, nil);
    });
}

static void (*setAlpha)(id, SEL, CGFloat);
static CGFloat (*getAlpha)(id, SEL);
static void (*setIgnores)(id, SEL, BOOL);
static BOOL (*getIgnores)(id, SEL);

// Remembers the values the code asked for, then makes the window really transparent and click-through.
static void hide(NSWindow *w) {
    if (!w || objc_getAssociatedObject(w, kLogicalAlpha)) return;
    objc_setAssociatedObject(w, kLogicalAlpha, @(getAlpha(w, @selector(alphaValue))), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(w, kLogicalIgnoresMouse, @(getIgnores(w, @selector(ignoresMouseEvents))), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    setAlpha(w, @selector(setAlphaValue:), 0);
    setIgnores(w, @selector(setIgnoresMouseEvents:), YES);
    // The open/zoom/fade animations of alerts and document windows drive the window server's alpha
    // directly: with them a window at alpha 0 still flashes on screen.
    w.animationBehavior = NSWindowAnimationBehaviorNone;
}

// Every way of putting a window on screen passes here first, whatever initializer made it.
static void hideBeforeOrderingIn(NSWindow *w) {
    hide(w);
    if (getAlpha(w, @selector(alphaValue)) != 0) {
        headlessLog(@"visible alpha", [NSString stringWithFormat:@"%@ '%@' reset to 0", NSStringFromClass(w.class), w.title]);
        setAlpha(w, @selector(setAlphaValue:), 0);
    }
    if (w.animationBehavior != NSWindowAnimationBehaviorNone) w.animationBehavior = NSWindowAnimationBehaviorNone;
}

static void hideWindows(void) {
    static id (*initRect)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
    static id (*initRectScreen)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL, NSScreen *);
    Class window = NSWindow.class;

    getAlpha = (void *)replace(window, @selector(alphaValue), ^CGFloat(NSWindow *w) {
        NSNumber *logical = calledBySystem(__builtin_return_address(0)) ? nil : objc_getAssociatedObject(w, kLogicalAlpha);
        return logical ? logical.doubleValue : getAlpha(w, @selector(alphaValue));
    });
    setAlpha = (void *)replace(window, @selector(setAlphaValue:), ^(NSWindow *w, CGFloat value) {
        objc_setAssociatedObject(w, kLogicalAlpha, @(value), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        setAlpha(w, @selector(setAlphaValue:), 0);
    });
    getIgnores = (void *)replace(window, @selector(ignoresMouseEvents), ^BOOL(NSWindow *w) {
        NSNumber *logical = calledBySystem(__builtin_return_address(0)) ? nil : objc_getAssociatedObject(w, kLogicalIgnoresMouse);
        return logical ? logical.boolValue : getIgnores(w, @selector(ignoresMouseEvents));
    });
    setIgnores = (void *)replace(window, @selector(setIgnoresMouseEvents:), ^(NSWindow *w, BOOL value) {
        objc_setAssociatedObject(w, kLogicalIgnoresMouse, @(value), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        setIgnores(w, @selector(setIgnoresMouseEvents:), YES);
    });
    initRect = (void *)replace(window, @selector(initWithContentRect:styleMask:backing:defer:),
        ^id(NSWindow *w, NSRect rect, NSWindowStyleMask style, NSBackingStoreType backing, BOOL deferred) {
            NSWindow *result = initRect(w, @selector(initWithContentRect:styleMask:backing:defer:), rect, style, backing, deferred);
            hide(result);
            return result;
        });
    initRectScreen = (void *)replace(window, @selector(initWithContentRect:styleMask:backing:defer:screen:),
        ^id(NSWindow *w, NSRect rect, NSWindowStyleMask style, NSBackingStoreType backing, BOOL deferred, NSScreen *screen) {
            NSWindow *result = initRectScreen(w, @selector(initWithContentRect:styleMask:backing:defer:screen:), rect, style, backing, deferred, screen);
            hide(result);
            return result;
        });

    static void (*orderWindow)(id, SEL, NSWindowOrderingMode, NSInteger);
    static void (*orderFront)(id, SEL, id);
    static void (*orderFrontRegardless)(id, SEL);
    static void (*makeKeyAndOrderFront)(id, SEL, id);
    static void (*orderBack)(id, SEL, id);
    orderWindow = (void *)replace(window, @selector(orderWindow:relativeTo:), ^(NSWindow *w, NSWindowOrderingMode mode, NSInteger other) {
        if (mode != NSWindowOut) hideBeforeOrderingIn(w);
        orderWindow(w, @selector(orderWindow:relativeTo:), mode, other);
    });
    orderFront = (void *)replace(window, @selector(orderFront:), ^(NSWindow *w, id sender) {
        hideBeforeOrderingIn(w);
        orderFront(w, @selector(orderFront:), sender);
    });
    orderFrontRegardless = (void *)replace(window, @selector(orderFrontRegardless), ^(NSWindow *w) {
        hideBeforeOrderingIn(w);
        orderFrontRegardless(w, @selector(orderFrontRegardless));
    });
    makeKeyAndOrderFront = (void *)replace(window, @selector(makeKeyAndOrderFront:), ^(NSWindow *w, id sender) {
        hideBeforeOrderingIn(w);
        makeKeyAndOrderFront(w, @selector(makeKeyAndOrderFront:), sender);
    });
    orderBack = (void *)replace(window, @selector(orderBack:), ^(NSWindow *w, id sender) {
        hideBeforeOrderingIn(w);
        orderBack(w, @selector(orderBack:), sender);
    });
}

// A status item would sit in the real menu bar: it stays logically visible, really hidden.
static const void *kLogicalStatusVisible = &kLogicalStatusVisible;
static void hideStatusItems(void) {
    static id (*statusItem)(id, SEL, CGFloat);
    static void (*setVisible)(id, SEL, BOOL);
    static BOOL (*getVisible)(id, SEL);
    Class item = NSStatusItem.class;
    setVisible = (void *)replace(item, @selector(setVisible:), ^(NSStatusItem *i, BOOL value) {
        objc_setAssociatedObject(i, kLogicalStatusVisible, @(value), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        setVisible(i, @selector(setVisible:), NO);
    });
    getVisible = (void *)replace(item, @selector(isVisible), ^BOOL(NSStatusItem *i) {
        NSNumber *logical = calledBySystem(__builtin_return_address(0)) ? nil : objc_getAssociatedObject(i, kLogicalStatusVisible);
        return logical ? logical.boolValue : getVisible(i, @selector(isVisible));
    });
    statusItem = (void *)replace(NSStatusBar.class, @selector(statusItemWithLength:), ^id(NSStatusBar *bar, CGFloat length) {
        NSStatusItem *result = statusItem(bar, @selector(statusItemWithLength:), length);
        if (result) {
            objc_setAssociatedObject(result, kLogicalStatusVisible, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            setVisible(result, @selector(setVisible:), NO);
            hide(result.button.window);
        }
        return result;
    });
}

// Backstop for any path the hooks above miss: the window server is the judge. A window of this
// process on screen with alpha > 0 inside a display is hidden at once and counted; the run then
// exits 1 (the log names the window), so a regression cannot pass unnoticed.
static volatile int visibleWindows;
static NSMutableSet<NSNumber *> *reportedWindows;

BOOL GoalongHeadlessWindowInfoIsVisible(NSDictionary *info, pid_t pid, NSArray<NSValue *> *displays) {
    if ([info[(id)kCGWindowOwnerPID] intValue] != pid || [info[(id)kCGWindowAlpha] doubleValue] <= 0.001) return NO;
    CGRect bounds;
    if (![info[(id)kCGWindowBounds] isKindOfClass:NSDictionary.class]
        || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &bounds)
        || bounds.size.width < 2 || bounds.size.height < 2) return NO;
    for (NSValue *display in displays) {
        if (CGRectIntersectsRect(display.rectValue, bounds)) return YES;
    }
    return NO;
}

NSArray<NSValue *> *GoalongHeadlessDisplayBounds(void) {
    uint32_t count = 0;
    CGDirectDisplayID ids[16];
    if (CGGetActiveDisplayList(16, ids, &count) != kCGErrorSuccess) return @[];
    NSMutableArray *result = [NSMutableArray array];
    for (uint32_t i = 0; i < count; i++) [result addObject:[NSValue valueWithRect:NSRectFromCGRect(CGDisplayBounds(ids[i]))]];
    return result;
}

NSInteger GoalongHeadlessVisibleWindowCount(void) { return visibleWindows; }
BOOL GoalongHeadlessActive(void) { return reportedWindows != nil; }

static void watchVisibleWindows(void) {
    reportedWindows = [NSMutableSet set];
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), 100 * NSEC_PER_MSEC, 20 * NSEC_PER_MSEC);
    pid_t me = getpid();
    dispatch_source_set_event_handler(timer, ^{
        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
        if (!list) return;
        NSArray<NSValue *> *displays = GoalongHeadlessDisplayBounds();
        for (NSDictionary *info in (__bridge NSArray *)list) {
            if (!GoalongHeadlessWindowInfoIsVisible(info, me, displays)) continue;
            NSNumber *number = info[(id)kCGWindowNumber];
            NSDictionary *boundsInfo = info[(id)kCGWindowBounds];
            int layer = [info[(id)kCGWindowLayer] intValue];
            __sync_fetch_and_add(&visibleWindows, 1);
            dispatch_async(dispatch_get_main_queue(), ^{
                NSWindow *w = [NSApp windowWithWindowNumber:number.integerValue];
                if (w) { hide(w); setAlpha(w, @selector(setAlphaValue:), 0); }
                if ([reportedWindows containsObject:number]) return;
                [reportedWindows addObject:number];
                fprintf(stderr, "[headless-tests] VISIBLE window %ld (%s '%s', layer %d, bounds %s): hidden; this run will fail\n",
                        (long)number.integerValue, w ? NSStringFromClass(w.class).UTF8String : "not an NSWindow",
                        w ? w.title.UTF8String : "", layer, boundsInfo.description.UTF8String);
            });
        }
        CFRelease(list);
    });
    dispatch_resume(timer);
    static dispatch_source_t keep;
    keep = timer;
}

static void failIfWindowsShowed(void) {
    if (visibleWindows == 0) return;
    fprintf(stderr, "[headless-tests] FAILED: a test window was visible on screen %d time(s) (see the VISIBLE lines above)\n", visibleWindows);
    _exit(1);
}

static void blockActivation(void) {
    static BOOL (*setPolicy)(id, SEL, NSApplicationActivationPolicy);
    static NSApplicationActivationPolicy (*getPolicy)(id, SEL);
    static NSApplicationPresentationOptions (*getPresentation)(id, SEL);
    Class app = NSApplication.class;

    replace(app, @selector(activateIgnoringOtherApps:), ^(NSApplication *a, BOOL flag) {
        headlessLog(@"activation", @"NSApplication activateIgnoringOtherApps:");
    });
    replace(app, NSSelectorFromString(@"activate"), ^(NSApplication *a) {
        headlessLog(@"activation", @"NSApplication activate");
    });
    // .regular shows a Dock icon and .accessory can still be activated by AppKit's private paths:
    // the real policy stays .prohibited (the default of the unbundled xctest process), which the
    // system never activates nor makes key.
    setPolicy = (void *)replace(app, @selector(setActivationPolicy:), ^BOOL(NSApplication *a, NSApplicationActivationPolicy policy) {
        logicalPolicy = @(policy);
        setPolicy(a, @selector(setActivationPolicy:), NSApplicationActivationPolicyProhibited);
        return YES;
    });
    getPolicy = (void *)replace(app, @selector(activationPolicy), ^NSApplicationActivationPolicy(NSApplication *a) {
        if (calledBySystem(__builtin_return_address(0))) return getPolicy(a, @selector(activationPolicy));
        return logicalPolicy ? (NSApplicationActivationPolicy)logicalPolicy.integerValue : getPolicy(a, @selector(activationPolicy));
    });
    // Kiosk options (hidden Dock and menu bar) are system-wide: keep them logical only.
    replace(app, @selector(setPresentationOptions:), ^(NSApplication *a, NSApplicationPresentationOptions options) {
        logicalPresentation = @(options);
    });
    getPresentation = (void *)replace(app, @selector(presentationOptions), ^NSApplicationPresentationOptions(NSApplication *a) {
        if (calledBySystem(__builtin_return_address(0))) return getPresentation(a, @selector(presentationOptions));
        return logicalPresentation ? (NSApplicationPresentationOptions)logicalPresentation.unsignedIntegerValue
                                   : getPresentation(a, @selector(presentationOptions));
    });

    Class running = NSRunningApplication.class;
    replace(running, @selector(activateWithOptions:), ^BOOL(NSRunningApplication *r, NSApplicationActivationOptions options) {
        headlessLog(@"activation", [NSString stringWithFormat:@"NSRunningApplication activateWithOptions: %@", r.bundleIdentifier]);
        return YES;
    });
    replace(running, NSSelectorFromString(@"activateFromApplication:options:"), ^BOOL(NSRunningApplication *r, id from, NSApplicationActivationOptions options) {
        headlessLog(@"activation", [NSString stringWithFormat:@"NSRunningApplication activateFromApplication:options: %@", r.bundleIdentifier]);
        return YES;
    });
}

static void blockLaunchServices(void) {
    Class ws = NSWorkspace.class;
    replace(ws, @selector(openURL:), ^BOOL(NSWorkspace *w, NSURL *url) {
        headlessLog(@"open", [NSString stringWithFormat:@"openURL: %@", url]);
        return YES;
    });
    replace(ws, @selector(openURL:configuration:completionHandler:),
        ^(NSWorkspace *w, NSURL *url, id configuration, void (^completion)(NSRunningApplication *, NSError *)) {
            headlessLog(@"open", [NSString stringWithFormat:@"openURL:configuration: %@", url]);
            runCompletion(completion);
        });
    replace(ws, @selector(openURLs:withApplicationAtURL:configuration:completionHandler:),
        ^(NSWorkspace *w, NSArray<NSURL *> *urls, NSURL *application, id configuration, void (^completion)(NSRunningApplication *, NSError *)) {
            headlessLog(@"open", [NSString stringWithFormat:@"openURLs:withApplicationAtURL: %@ %@", urls, application]);
            runCompletion(completion);
        });
    replace(ws, @selector(openApplicationAtURL:configuration:completionHandler:),
        ^(NSWorkspace *w, NSURL *application, id configuration, void (^completion)(NSRunningApplication *, NSError *)) {
            headlessLog(@"open", [NSString stringWithFormat:@"openApplicationAtURL: %@", application]);
            runCompletion(completion);
        });
    replace(ws, @selector(activateFileViewerSelectingURLs:), ^(NSWorkspace *w, NSArray<NSURL *> *urls) {
        headlessLog(@"open", [NSString stringWithFormat:@"activateFileViewerSelectingURLs: %@", urls]);
    });
    replace(ws, @selector(selectFile:inFileViewerRootedAtPath:), ^BOOL(NSWorkspace *w, NSString *path, NSString *root) {
        headlessLog(@"open", [NSString stringWithFormat:@"selectFile: %@", path]);
        return YES;
    });
    replace(ws, NSSelectorFromString(@"openFile:"), ^BOOL(NSWorkspace *w, NSString *path) {
        headlessLog(@"open", [NSString stringWithFormat:@"openFile: %@", path]);
        return YES;
    });
    replace(ws, NSSelectorFromString(@"openFile:withApplication:"), ^BOOL(NSWorkspace *w, NSString *path, NSString *application) {
        headlessLog(@"open", [NSString stringWithFormat:@"openFile:withApplication: %@ %@", path, application]);
        return YES;
    });
    replace(ws, NSSelectorFromString(@"launchApplication:"), ^BOOL(NSWorkspace *w, NSString *application) {
        headlessLog(@"open", [NSString stringWithFormat:@"launchApplication: %@", application]);
        return YES;
    });
}

// Test suites: every `UserDefaults(suiteName:)` made while the tests run is remembered when its
// plist did not exist yet. At exit (and on demand) the plist is deleted again, so a bare
// `swift test` leaves no `<suite>.plist` in ~/Library/Preferences. A plist that already existed
// (the owner's real suites) is never recorded and never touched, and only UUID-named suites are
// recorded at all. SIGINT, SIGTERM, SIGHUP and crashes (SIGABRT, SIGTRAP, SIGSEGV, SIGBUS, SIGILL) clean too through an async-signal-safe handler; SIGKILL cannot be caught: use scripts/clean_leaked_test_prefs.sh.
static NSMutableSet<NSString *> *createdSuites;
static NSLock *suiteLock;
// The same plist paths as plain C strings, for the crash handler: it may only call
// async-signal-safe functions (unlink), never Objective-C, malloc or locks.
#define kMaxCrashPaths 4096
static char *crashPaths[kMaxCrashPaths];
static volatile int crashPathCount;

// Only names a test made unique with a UUID are ever recorded. A real domain name (an app bundle
// id, a production suite) never matches, so the hook can never delete the owner's real defaults.
static BOOL isTestSuiteName(NSString *name) {
    static NSRegularExpression *uuid;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uuid = [NSRegularExpression regularExpressionWithPattern:@"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
                                                         options:0 error:nil];
    });
    return [uuid firstMatchInString:name options:0 range:NSMakeRange(0, name.length)] != nil;
}

// cfprefsd ignores CFFIXED_USER_HOME: suite plists land in the account's real home, so that is
// the folder to look at (NSHomeDirectory() would point at the throwaway home and see nothing).
static NSString *realHomeDirectory(void) {
    struct passwd *entry = getpwuid(getuid());
    return entry && entry->pw_dir ? [NSString stringWithUTF8String:entry->pw_dir] : NSHomeDirectory();
}

// T-043 T1 tour 3: every suite a test names (`UserDefaults(suiteName: "goalong-permission-tests-<UUID>")`, the
// gallery's `goalong-gallery-<UUID>`, …) lives in the throwaway HOME, never in ~/Library/Preferences, where cfprefsd
// writes the plist seconds after the process exits, out of reach of any cleanup. A bare name becomes
// `<throwaway HOME>/goalong-test-preferences/<name>` in initWithSuiteName: and in the persistent-domain methods, so
// `removePersistentDomain(forName:)` with the bare name reaches the same file. Absolute names, NSGlobalDomain, the
// other NS*Domain names, `com.apple.*`, `kCFPreferences*` and `.GlobalPreferences` stay as they are.
static NSString *testPreferencesFolder;

static NSString *throwawayPreferencesFolder(void) {
    const char *home = getenv("GOALONG_TEST_HOME");
    if (!home || !*home) home = getenv("CFFIXED_USER_HOME");
    NSString *base = (home && *home) ? [NSString stringWithUTF8String:home] : NSTemporaryDirectory();
    return [base stringByAppendingPathComponent:@"goalong-test-preferences"];
}

static BOOL keepsItsDomain(NSString *name) {
    if (![name isKindOfClass:NSString.class] || name.length == 0) return YES;
    if ([name hasPrefix:@"/"] || [name hasPrefix:@"~"] || [name hasPrefix:@"."] || [name containsString:@"/"]) return YES;
    return [name isEqualToString:NSGlobalDomain] || [name isEqualToString:NSArgumentDomain]
        || [name isEqualToString:NSRegistrationDomain] || [name hasPrefix:@"com.apple."] || [name hasPrefix:@"kCFPreferences"];
}

static NSString *isolatedDomainName(NSString *name) {
    if (!testPreferencesFolder || keepsItsDomain(name)) return name;
    return [testPreferencesFolder stringByAppendingPathComponent:name];
}

static NSString *suitePlistPath(NSString *name) {
    if ([name containsString:@"/"] || name.length == 0) return nil;
    NSString *isolated = isolatedDomainName(name);
    if (isolated != name) return [isolated stringByAppendingString:@".plist"];
    return [[realHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"]
        stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]];
}

static void trackSuites(void) {
    testPreferencesFolder = throwawayPreferencesFolder();
    [NSFileManager.defaultManager createDirectoryAtPath:testPreferencesFolder withIntermediateDirectories:YES attributes:nil error:nil];
    createdSuites = [NSMutableSet set];
    suiteLock = [[NSLock alloc] init];
    static id (*initSuite)(id, SEL, NSString *);
    initSuite = (void *)replace(NSUserDefaults.class, @selector(initWithSuiteName:), ^id(NSUserDefaults *d, NSString *name) {
        NSString *path = (name && isTestSuiteName(name)) ? suitePlistPath(name) : nil;
        if (path && ![NSFileManager.defaultManager fileExistsAtPath:path]) {
            [suiteLock lock];
            [createdSuites addObject:name];
            if (crashPathCount < kMaxCrashPaths) {
                crashPaths[crashPathCount] = strdup(path.fileSystemRepresentation);
                __sync_synchronize();   // the pointer is written before the count that publishes it
                crashPathCount++;
            }
            [suiteLock unlock];
        }
        return initSuite(d, @selector(initWithSuiteName:), isolatedDomainName(name));
    });
    static NSDictionary *(*getDomain)(id, SEL, NSString *);
    getDomain = (void *)replace(NSUserDefaults.class, @selector(persistentDomainForName:), ^NSDictionary *(NSUserDefaults *d, NSString *name) {
        return getDomain(d, @selector(persistentDomainForName:), isolatedDomainName(name));
    });
    static void (*setDomain)(id, SEL, NSDictionary *, NSString *);
    setDomain = (void *)replace(NSUserDefaults.class, @selector(setPersistentDomain:forName:), ^(NSUserDefaults *d, NSDictionary *domain, NSString *name) {
        setDomain(d, @selector(setPersistentDomain:forName:), domain, isolatedDomainName(name));
    });
    static void (*removeDomain)(id, SEL, NSString *);
    removeDomain = (void *)replace(NSUserDefaults.class, @selector(removePersistentDomainForName:), ^(NSUserDefaults *d, NSString *name) {
        removeDomain(d, @selector(removePersistentDomainForName:), isolatedDomainName(name));
    });
    static void (*addSuite)(id, SEL, NSString *);
    addSuite = (void *)replace(NSUserDefaults.class, @selector(addSuiteNamed:), ^(NSUserDefaults *d, NSString *name) {
        addSuite(d, @selector(addSuiteNamed:), isolatedDomainName(name));
    });
    static void (*removeSuite)(id, SEL, NSString *);
    removeSuite = (void *)replace(NSUserDefaults.class, @selector(removeSuiteNamed:), ^(NSUserDefaults *d, NSString *name) {
        removeSuite(d, @selector(removeSuiteNamed:), isolatedDomainName(name));
    });
}

NSString *GoalongHeadlessSuitePlistPath(NSString *name) { return suitePlistPath(name); }

// R-286 F1: a `goalong-tests-defaults-*` plist left in the account's ~/Library/Preferences by a test process that
// is gone (older builds wrote the throwaway suite there; cfprefsd writes it seconds after exit, and SIGKILL skips
// every cleanup). Only that prefix, only regular files, only when the writer is surely gone: `<pid>-…` with a dead
// pid, or the older UUID-only name untouched for 2 minutes. The file is unlinked and cfprefsd is not asked to
// empty the domain: that request makes it write an empty plist back a few seconds later.
NSInteger GoalongHeadlessSweepOrphanedTestPreferences(void) {
    static NSRegularExpression *withPid, *uuidOnly;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Strict (tour 3): `<pid>-[<tag>-]<UUID>` or the legacy `<UUID>`, nothing else. The legacy name is tried
        // first, so a UUID whose first block is all digits (`12345678-…`) is never read as a pid.
        withPid = [NSRegularExpression regularExpressionWithPattern:@"^goalong-tests-defaults-([0-9]{1,9})-(?:[A-Za-z]+-)?[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\.plist$" options:0 error:nil];
        uuidOnly = [NSRegularExpression regularExpressionWithPattern:@"^goalong-tests-defaults-[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\.plist$" options:0 error:nil];
    });
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *folder = [realHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"];
    NSInteger removed = 0;
    for (NSString *file in [files contentsOfDirectoryAtPath:folder error:nil]) {
        if (![file hasPrefix:@"goalong-tests-defaults-"]) continue;
        NSString *path = [folder stringByAppendingPathComponent:file];
        NSDictionary *attributes = [files attributesOfItemAtPath:path error:nil];
        if (![attributes.fileType isEqualToString:NSFileTypeRegular]) continue;
        NSRange all = NSMakeRange(0, file.length);
        BOOL orphan = NO;
        NSTextCheckingResult *match = nil;
        if ([uuidOnly firstMatchInString:file options:0 range:all]) {
            NSDate *modified = attributes.fileModificationDate;
            orphan = modified && -modified.timeIntervalSinceNow > 120;
        } else if ((match = [withPid firstMatchInString:file options:0 range:all])) {
            long long pid = [[file substringWithRange:[match rangeAtIndex:1]] longLongValue];
            // pid 0 would signal the whole process group: never call kill() with it.
            orphan = pid <= 0 || pid > INT_MAX || (kill((pid_t)pid, 0) != 0 && errno == ESRCH);
        }
        if (orphan && unlink(path.fileSystemRepresentation) == 0) removed++;
    }
    return removed;
}

// Deletes the plist files only. Asking cfprefsd to remove the domain (removePersistentDomain) makes it
// write the empty domain back a moment later, which re-creates the file after the cleanup.
static void unlinkSuitePlists(NSArray<NSString *> *names) {
    for (NSString *name in names) {
        NSString *path = suitePlistPath(name);
        if (path) [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    }
}

void GoalongHeadlessCleanLeakedDefaultSuites(void) {
    [suiteLock lock];
    NSArray<NSString *> *names = createdSuites.allObjects;
    [createdSuites removeAllObjects];
    [suiteLock unlock];
    unlinkSuitePlists(names);
}

// At exit a write already queued in cfprefsd can still land: look again once after a short pause.
// Orphans of other test processes that ended during this run go too.
static void cleanAtExit(void) {
    GoalongHeadlessSweepOrphanedTestPreferences();
    [suiteLock lock];
    NSArray<NSString *> *names = createdSuites.allObjects;
    [suiteLock unlock];
    unlinkSuitePlists(names);
    if (names.count > 0) { usleep(300 * 1000); unlinkSuitePlists(names); }
}

// Only this suite, and only when this run created it: other tests' suites stay tracked.
void GoalongHeadlessCleanLeakedDefaultSuite(NSString *name) {
    [suiteLock lock];
    // Stays recorded: a queued cfprefsd write can re-create the file, the exit cleanup removes it again.
    BOOL tracked = [createdSuites containsObject:name];
    [suiteLock unlock];
    if (tracked) unlinkSuitePlists(@[name]);
}

// Ctrl-C, a timeout kill or a crash: delete the recorded plists with unlink() only (async-signal-safe),
// then let the default action end the process.
static void cleanOnSignal(int sig) {
    int count = crashPathCount;
    for (int i = 0; i < count && i < kMaxCrashPaths; i++) {
        if (crashPaths[i]) unlink(crashPaths[i]);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

// Preferences (T-043 T1): under `swift test`, +[NSUserDefaults standardUserDefaults] is xctest's real domain
// on this Mac (cfprefsd ignores CFFIXED_USER_HOME). For the whole run it returns one throwaway suite instead.
// `GoalongDefaults.standard` calls +standardUserDefaults (GOALONG_TEST_DEFAULTS_HOOK=1), so SwiftUI `@AppStorage`,
// AppKit, app and test code share that suite and the gallery guards see every read. Installed before them.
// R-286 F1: the suite name is an absolute path inside the throwaway HOME, so cfprefsd writes its plist there, never
// in ~/Library/Preferences (where it landed seconds after exit, out of reach of any cleanup); the HOME goes at the end.
static NSUserDefaults *isolatedStandardSuite;
static IMP replaceClassMethod(Class cls, SEL sel, id block);

// `<throwaway HOME>/goalong-test-preferences/goalong-tests-defaults-<pid>-<tag><UUID>` (cfprefsd adds `.plist`).
// Never `…/Library/Preferences/<name>`: when that path lies under the account's home (CI puts the throwaway HOME in
// /Users/runner/work/_temp), cfprefsd maps it to the plain domain `<name>` in ~/Library/Preferences.
static NSString *throwawaySuiteName(NSString *tag) {
    NSString *file = [NSString stringWithFormat:@"goalong-tests-defaults-%d-%@%@", getpid(), tag, NSUUID.UUID.UUIDString];
    return [throwawayPreferencesFolder() stringByAppendingPathComponent:file];
}

static void isolateStandardDefaults(void) {
    // Always this process's own suite: a test process started by another one never shares its parent's.
    NSString *name = throwawaySuiteName(@"");
    setenv("GOALONG_TEST_DEFAULTS_SUITE", name.fileSystemRepresentation, 1);
    isolatedStandardSuite = [[NSUserDefaults alloc] initWithSuiteName:name];
    if (!isolatedStandardSuite) return;
    replaceClassMethod(NSUserDefaults.class, @selector(standardUserDefaults), ^id(id cls) {
        return isolatedStandardSuite;
    });
    setenv("GOALONG_TEST_DEFAULTS_HOOK", "1", 1);
}

// Gallery guards (`make gallery`, `GallerySmokeTests`). Installed once at load, active only between
// GoalongGalleryGuardsBegin() and GoalongGalleryGuardsTake(). While active: ordering a window
// on screen, presenting a sheet or a modal and creating a status item are refused and recorded;
// every URL request fails and is counted; launching an NSTask is refused and counted; and
// +[NSUserDefaults standardUserDefaults] called from the test bundle returns a throwaway suite and
// is counted, with the stack of the first call. Outside a session every method behaves as before.
static volatile BOOL galleryActive;
static NSMutableArray<NSString *> *galleryViolations;
static NSInteger galleryNetwork, galleryTasks, galleryStandard;
static NSString *galleryStandardStack;
static NSUserDefaults *galleryStandardSuite;
static NSLock *galleryLock;
static const char *ownImage;

static void galleryRecord(NSString *kind, NSString *detail) {
    [galleryLock lock];
    [galleryViolations addObject:[NSString stringWithFormat:@"%@: %@", kind, detail]];
    [galleryLock unlock];
    fprintf(stderr, "[gallery-guard] refused %s: %s\n", kind.UTF8String, detail.UTF8String);
}

static BOOL calledByTestBundle(const void *returnAddress) {
    Dl_info info;
    if (!ownImage || !dladdr(returnAddress, &info) || !info.dli_fname) return NO;
    return strcmp(info.dli_fname, ownImage) == 0;
}

@interface GoalongGalleryURLProtocol : NSURLProtocol
@end
@implementation GoalongGalleryURLProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if (!galleryActive) return NO;
    [galleryLock lock]; galleryNetwork++; [galleryLock unlock];
    fprintf(stderr, "[gallery-guard] refused request: %s\n", request.URL.absoluteString.UTF8String);
    return YES;
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
}
- (void)stopLoading {}
@end

static NSURLSessionConfiguration *guardedConfiguration(NSURLSessionConfiguration *configuration) {
    if (!configuration) return configuration;
    NSMutableArray *classes = [configuration.protocolClasses mutableCopy] ?: [NSMutableArray array];
    if (![classes containsObject:GoalongGalleryURLProtocol.class]) [classes insertObject:GoalongGalleryURLProtocol.class atIndex:0];
    configuration.protocolClasses = classes;
    return configuration;
}

static IMP replaceClassMethod(Class cls, SEL sel, id block) {
    return replace(object_getClass(cls), sel, block);
}

static void installTaskGuard(Class cls) {
    __block BOOL (*launchAndReturnError)(id, SEL, NSError **) = NULL;
    __block void (*launch)(id, SEL) = NULL;
    launchAndReturnError = (void *)replace(cls, @selector(launchAndReturnError:), ^BOOL(NSTask *task, NSError **error) {
        if (galleryActive) {
            [galleryLock lock]; galleryTasks++; [galleryLock unlock];
            fprintf(stderr, "[gallery-guard] refused NSTask: %s\n", task.executableURL.path.UTF8String ?: "?");
            if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EPERM userInfo:nil];
            return NO;
        }
        return launchAndReturnError(task, @selector(launchAndReturnError:), error);
    });
    launch = (void *)replace(cls, @selector(launch), ^(NSTask *task) {
        if (galleryActive) {
            [galleryLock lock]; galleryTasks++; [galleryLock unlock];
            fprintf(stderr, "[gallery-guard] refused NSTask launch: %s\n", task.launchPath.UTF8String ?: "?");
            return;
        }
        launch(task, @selector(launch));
    });
}

static void installGalleryGuards(void) {
    galleryViolations = [NSMutableArray array];
    galleryLock = [[NSLock alloc] init];
    Dl_info info;
    if (dladdr((const void *)&installGalleryGuards, &info) && info.dli_fname) ownImage = strdup(info.dli_fname);
    [NSURLProtocol registerClass:GoalongGalleryURLProtocol.class];

    Class window = NSWindow.class;
    static void (*orderFront)(id, SEL, id);
    static void (*orderFrontRegardless)(id, SEL);
    static void (*makeKeyAndOrderFront)(id, SEL, id);
    static void (*beginSheet)(id, SEL, NSWindow *, id);
    static void (*beginCriticalSheet)(id, SEL, NSWindow *, id);
    orderFront = (void *)replace(window, @selector(orderFront:), ^(NSWindow *w, id sender) {
        if (galleryActive) { galleryRecord(@"orderFront:", NSStringFromClass(w.class)); return; }
        orderFront(w, @selector(orderFront:), sender);
    });
    orderFrontRegardless = (void *)replace(window, @selector(orderFrontRegardless), ^(NSWindow *w) {
        if (galleryActive) { galleryRecord(@"orderFrontRegardless", NSStringFromClass(w.class)); return; }
        orderFrontRegardless(w, @selector(orderFrontRegardless));
    });
    makeKeyAndOrderFront = (void *)replace(window, @selector(makeKeyAndOrderFront:), ^(NSWindow *w, id sender) {
        if (galleryActive) { galleryRecord(@"makeKeyAndOrderFront:", NSStringFromClass(w.class)); return; }
        makeKeyAndOrderFront(w, @selector(makeKeyAndOrderFront:), sender);
    });
    beginSheet = (void *)replace(window, @selector(beginSheet:completionHandler:), ^(NSWindow *w, NSWindow *sheet, id handler) {
        if (galleryActive) { galleryRecord(@"beginSheet:completionHandler:", NSStringFromClass(sheet.class)); return; }
        beginSheet(w, @selector(beginSheet:completionHandler:), sheet, handler);
    });
    beginCriticalSheet = (void *)replace(window, @selector(beginCriticalSheet:completionHandler:), ^(NSWindow *w, NSWindow *sheet, id handler) {
        if (galleryActive) { galleryRecord(@"beginCriticalSheet:completionHandler:", NSStringFromClass(sheet.class)); return; }
        beginCriticalSheet(w, @selector(beginCriticalSheet:completionHandler:), sheet, handler);
    });

    static NSModalResponse (*runModalForWindow)(id, SEL, NSWindow *);
    runModalForWindow = (void *)replace(NSApplication.class, @selector(runModalForWindow:), ^NSModalResponse(NSApplication *a, NSWindow *w) {
        if (galleryActive) { galleryRecord(@"runModalForWindow:", NSStringFromClass(w.class)); return NSModalResponseAbort; }
        return runModalForWindow(a, @selector(runModalForWindow:), w);
    });
    static NSModalResponse (*alertRunModal)(id, SEL);
    static void (*alertBeginSheet)(id, SEL, NSWindow *, id);
    alertRunModal = (void *)replace(NSAlert.class, @selector(runModal), ^NSModalResponse(NSAlert *alert) {
        if (galleryActive) { galleryRecord(@"NSAlert runModal", alert.messageText ?: @""); return NSAlertFirstButtonReturn; }
        return alertRunModal(alert, @selector(runModal));
    });
    alertBeginSheet = (void *)replace(NSAlert.class, @selector(beginSheetModalForWindow:completionHandler:), ^(NSAlert *alert, NSWindow *w, id handler) {
        if (galleryActive) { galleryRecord(@"NSAlert beginSheetModalForWindow:", alert.messageText ?: @""); return; }
        alertBeginSheet(alert, @selector(beginSheetModalForWindow:completionHandler:), w, handler);
    });
    static id (*statusItem)(id, SEL, CGFloat);
    statusItem = (void *)replace(NSStatusBar.class, @selector(statusItemWithLength:), ^id(NSStatusBar *bar, CGFloat length) {
        if (galleryActive) { galleryRecord(@"NSStatusBar statusItemWithLength:", @"menu bar item"); return nil; }
        return statusItem(bar, @selector(statusItemWithLength:), length);
    });

    // NSTask is a class cluster: `Process()` / `[NSTask new]` is a private subclass that overrides both
    // selectors, so the guard goes on that subclass too (each class keeps its own original).
    installTaskGuard(NSTask.class);
    Class concreteTask = [[NSTask alloc] init].class;
    if (concreteTask && concreteTask != NSTask.class) installTaskGuard(concreteTask);

    static id (*sessionWithConfiguration)(id, SEL, NSURLSessionConfiguration *);
    static id (*sessionWithConfigurationDelegate)(id, SEL, NSURLSessionConfiguration *, id, NSOperationQueue *);
    sessionWithConfiguration = (void *)replaceClassMethod(NSURLSession.class, @selector(sessionWithConfiguration:),
        ^id(id cls, NSURLSessionConfiguration *configuration) {
            return sessionWithConfiguration(cls, @selector(sessionWithConfiguration:), galleryActive ? guardedConfiguration(configuration) : configuration);
        });
    sessionWithConfigurationDelegate = (void *)replaceClassMethod(NSURLSession.class, @selector(sessionWithConfiguration:delegate:delegateQueue:),
        ^id(id cls, NSURLSessionConfiguration *configuration, id delegate, NSOperationQueue *queue) {
            return sessionWithConfigurationDelegate(cls, @selector(sessionWithConfiguration:delegate:delegateQueue:),
                galleryActive ? guardedConfiguration(configuration) : configuration, delegate, queue);
        });

    static id (*standardDefaults)(id, SEL);
    standardDefaults = (void *)replaceClassMethod(NSUserDefaults.class, @selector(standardUserDefaults), ^id(id cls) {
        if (galleryActive && calledByTestBundle(__builtin_return_address(0))) {
            [galleryLock lock];
            galleryStandard++;
            if (!galleryStandardStack) galleryStandardStack = [NSThread.callStackSymbols componentsJoinedByString:@"\n"];
            NSUserDefaults *suite = galleryStandardSuite;
            [galleryLock unlock];
            if (suite) return suite;
        }
        return standardDefaults(cls, @selector(standardUserDefaults));
    });
}

void GoalongGalleryGuardsBegin(void) {
    // A fresh, empty suite each session, inside the throwaway HOME like the process-wide one.
    NSString *name = throwawaySuiteName(@"gallery-");
    NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:name];
    [galleryLock lock];
    [galleryViolations removeAllObjects];
    galleryNetwork = 0; galleryTasks = 0; galleryStandard = 0; galleryStandardStack = nil;
    galleryStandardSuite = suite;
    [galleryLock unlock];
    galleryActive = YES;
}

NSDictionary<NSString *, id> *GoalongGalleryGuardsTake(void) {
    galleryActive = NO;
    [galleryLock lock];
    NSDictionary *report = @{
        @"violations": [galleryViolations copy] ?: @[],
        @"network": @(galleryNetwork), @"tasks": @(galleryTasks), @"standardDefaults": @(galleryStandard),
        @"standardStack": galleryStandardStack ?: @"",
    };
    [galleryViolations removeAllObjects];
    galleryNetwork = 0; galleryTasks = 0; galleryStandard = 0; galleryStandardStack = nil;
    galleryStandardSuite = nil;
    [galleryLock unlock];
    return report;
}

BOOL GoalongGalleryGuardsInstalled(void) { return galleryLock != nil; }

// A bare `swift test` has no throwaway HOME (scripts/run_swift_tests.sh makes one): the gallery then read this
// Mac's real agent-activity index and ran 2-3x slower (main thread 8 s against 1.3 s, T-044 C9-02), and any test
// touching a data folder could meet real data. Without a throwaway HOME, the process makes its own before any test
// runs, as the runner does (CFFIXED_USER_HOME moves NSHomeDirectory and the Application Support folder).
static char throwawayHome[PATH_MAX];

static void removeThrowawayHome(void) {
    if (throwawayHome[0] && strncmp(throwawayHome, "/tmp/goalong-test-", 18) == 0) removefile(throwawayHome, NULL, REMOVEFILE_RECURSIVE);
}

static void useThrowawayHomeIfNone(void) {
    if (getenv("GOALONG_TEST_HOME") || getenv("CFFIXED_USER_HOME")) return;
    char template[] = "/tmp/goalong-test-XXXXXX";
    if (!mkdtemp(template)) return;
    strlcpy(throwawayHome, template, sizeof throwawayHome);
    setenv("GOALONG_TEST_HOME", template, 1);
    setenv("CFFIXED_USER_HOME", template, 1);
    atexit(removeThrowawayHome);
}

// T-048 B1: the real gamma driver (Braise CoreGraphicsDisplays) built under XCTest outside GitHub Actions
// would change the colors of this Mac. It stays inert and posts this notification; the running test fails
// here. Without a running test (setUp of a class, static init), the run exits 1 at the end.
static id currentTestCase;
static int realGammaBuildsOutsideTests;
@interface GoalongRealGammaObserver : NSObject
@end
@implementation GoalongRealGammaObserver
- (void)testCaseWillStart:(id)testCase { currentTestCase = testCase; }
- (void)testCaseDidFinish:(id)testCase { currentTestCase = nil; }
@end

static void failIfRealGammaDriverBuilt(void) {
    if (realGammaBuildsOutsideTests == 0) return;
    fprintf(stderr, "[headless-tests] FAILED: the real gamma driver was built %d time(s) outside a test\n", realGammaBuildsOutsideTests);
    _exit(1);
}

static void failOnRealGammaDriver(void) {
    Class centerClass = NSClassFromString(@"XCTestObservationCenter");
    Protocol *observation = NSProtocolFromString(@"XCTestObservation");
    if (centerClass && observation) {
        class_addProtocol(GoalongRealGammaObserver.class, observation);
        id center = ((id (*)(id, SEL))objc_msgSend)(centerClass, NSSelectorFromString(@"sharedTestObservationCenter"));
        static GoalongRealGammaObserver *observer;
        observer = [GoalongRealGammaObserver new];
        ((void (*)(id, SEL, id))objc_msgSend)(center, NSSelectorFromString(@"addTestObserver:"), observer);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:@"ai.goalong.tests.realGammaDriverBuilt" object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        SEL record = NSSelectorFromString(@"recordFailureWithDescription:inFile:atLine:expected:");
        id test = currentTestCase;
        if (test && [test respondsToSelector:record]) {
            ((void (*)(id, SEL, NSString *, NSString *, NSUInteger, BOOL))objc_msgSend)(test, record,
                @"The real gamma driver was built under XCTest outside CI (GITHUB_ACTIONS=true). Use a fake GammaDisplayDriving.",
                @__FILE__, (NSUInteger)__LINE__, NO);
        } else {
            realGammaBuildsOutsideTests++;
        }
    }];
}

// AppKit and SwiftUI ask HIToolbox's _IsFullTabbingEnabled(), which reads AppleKeyboardUIMode once and keeps it in a byte
// of this process. HIToolbox's own setter writes the user's preference and tells every app: never call it. The byte is
// found from the reader's code (adrp x8 / ldrb w8, [x8, #n] / ubfx w0, w8, #1, #1) and changed here only.
BOOL GoalongHeadlessSetKeyboardNavigation(BOOL on) {
#if defined(__arm64__)
    static uint8_t *mode;
    typedef Boolean (*Reader)(void);
    Reader reader = (Reader)dlsym(RTLD_DEFAULT, "_IsFullTabbingEnabled");
    if (!reader) return NO;
    reader();   // the preference is read now, not over our value later
    if (!mode) {
#if __has_feature(ptrauth_calls)
        const uint32_t *code = (const uint32_t *)ptrauth_strip((void *)reader, ptrauth_key_function_pointer);
#else
        const uint32_t *code = (const uint32_t *)(void *)reader;
#endif
        for (int i = 2; i < 200 && !mode; i++) {
            if (code[i] != 0x53010500) continue;
            uint32_t page = code[i - 2], load = code[i - 1];
            if ((page & 0x9F00001F) != 0x90000008 || (load & 0xFFC003FF) != 0x39400108) return NO;
            int64_t offset = ((int64_t)((page >> 5) & 0x7FFFF) << 2) | ((page >> 29) & 3);
            if (offset & (1 << 20)) offset -= (1 << 21);
            mode = (uint8_t *)((((uintptr_t)&code[i - 2]) & ~(uintptr_t)0xFFF) + (offset << 12)) + ((load >> 10) & 0xFFF);
        }
        if (!mode) return NO;
    }
    *mode = on ? (*mode | 2) : (*mode & ~2);
    return (reader() != 0) == (on != NO);
#else
    return NO;
#endif
}

@interface GoalongHeadlessTestSupport : NSObject
@end

@implementation GoalongHeadlessTestSupport
+ (void)load {
    NSDictionary *environment = NSProcessInfo.processInfo.environment;
    if (!NSClassFromString(@"XCTestCase") && !environment[@"XCTestConfigurationFilePath"]) return;
    useThrowawayHomeIfNone();
    trackSuites();
    GoalongHeadlessSweepOrphanedTestPreferences();
    isolateStandardDefaults();
    atexit(failIfRealGammaDriverBuilt);
    atexit(failIfWindowsShowed);   // atexit runs in reverse: this exits 1 after the suite cleanup
    atexit(cleanAtExit);
    if (![environment[@"GITHUB_ACTIONS"] isEqualToString:@"true"]) failOnRealGammaDriver();
    static const int signals[] = {SIGINT, SIGTERM, SIGHUP, SIGABRT, SIGTRAP, SIGSEGV, SIGBUS, SIGILL};
    for (size_t i = 0; i < sizeof signals / sizeof signals[0]; i++) signal(signals[i], cleanOnSignal);
    if ([environment[@"GOALONG_TESTS_VISIBLE"] isEqualToString:@"1"]) return;
    // The real mouse (RealClickTests) needs a visible window in front: on a throwaway Mac of GitHub only. Nothing else opens there either.
    if ([environment[@"GITHUB_ACTIONS"] isEqualToString:@"true"] && [environment[@"RUNNER_ENVIRONMENT"] isEqualToString:@"github-hosted"]
        && [environment[@"GOALONG_TESTS_REAL_MOUSE"] isEqualToString:@"1"]) {
        installGalleryGuards();
        blockLaunchServices();
        fprintf(stderr, "[headless-tests] real mouse: windows visible on this throwaway Mac, LaunchServices opens blocked\n");
        return;
    }
    installGalleryGuards();
    hideWindows();
    hideStatusItems();
    blockActivation();
    blockLaunchServices();
    watchVisibleWindows();
    fprintf(stderr, "[headless-tests] active: windows hidden, process prohibited, activation and LaunchServices opens blocked, visible-window watchdog on\n");
}
@end
