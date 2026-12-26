// The Mac side of TooD: the saved list, the server and notifications. Blood calls these from the main thread.
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>

bool tood_mac_visible(void);
static void watchMouse(void);
// The window is closed, and its Dock icon or a notification was clicked.
static BOOL wanted;

static NSMutableArray<NSData *> *replies;
static NSString *tapped;
static NSData *asked;
// Sets the notifications that were not allowed, once they are.
static void (^waiting)(void);

static uint64_t copy(NSData *from, uint8_t *out, size_t len) {
    if (from.length && from.length <= len) memcpy(out, from.bytes, from.length);
    return from.length;
}

// TOOD_FILE is for trying the app without touching the real list.
static NSURL *file(void) {
    NSString *other = NSProcessInfo.processInfo.environment[@"TOOD_FILE"];
    if (other.length) return [NSURL fileURLWithPath:other];
    NSURL *support = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                                                 appropriateForURL:nil create:YES error:nil];
    return [[support URLByAppendingPathComponent:@"TooD"] URLByAppendingPathComponent:@"todo.json"];
}

@interface TooDNotes : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation TooDNotes
- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)note
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done {
    (void)center;
    // At midnight only the number changes.
    if (!note.request.content.title.length) { done(UNNotificationPresentationOptionBadge); return; }
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound | UNNotificationPresentationOptionList);
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))done {
    (void)center;
    NSString *task = response.notification.request.identifier;
    dispatch_async(dispatch_get_main_queue(), ^{ tapped = task; [NSApp activateIgnoringOtherApps:YES]; wanted = !tood_mac_visible(); });
    done();
}
@end

static TooDNotes *notes;
static id awake;

static NSWindow *mainWindow(void) {
    for (NSWindow *w in NSApp.windows) if (w.styleMask & NSWindowStyleMaskTitled && w.styleMask & NSWindowStyleMaskResizable) return w;
    return nil;
}

// Blood's own handler treats Quit like closing the window, which here only hides it. Every change is
// saved before the next event is read, so the app can end at once, also when the Mac shuts down.
@interface TooDLife : NSObject <NSApplicationDelegate>
@property(nonatomic) id<NSApplicationDelegate> blood;
@end

@implementation TooDLife
- (BOOL)respondsToSelector:(SEL)which { return [super respondsToSelector:which] || [self.blood respondsToSelector:which]; }
- (id)forwardingTargetForSelector:(SEL)which { return [self.blood respondsToSelector:which] ? self.blood : nil; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app { (void)app; return NSTerminateNow; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)any { (void)app; wanted = !any; return any; }
@end

static TooDLife *life;

static void takeOver(void) {
    if (life || !NSApp.delegate) return;
    life = [TooDLife new];
    life.blood = NSApp.delegate;
    NSApp.delegate = life;
    for (NSMenuItem *top in NSApp.mainMenu.itemArray)
        for (NSMenuItem *item in top.submenu.itemArray)
            if (item.action == NSSelectorFromString(@"cmdQuit:")) { item.target = NSApp; item.action = @selector(terminate:); }
}

// Notifications need an app bundle; a bare program would crash asking for them.
static UNUserNotificationCenter *center(void) {
    return NSBundle.mainBundle.bundleIdentifier ? UNUserNotificationCenter.currentNotificationCenter : nil;
}

// The person may have allowed notifications in System Settings meanwhile.
static void retry(void) {
    if (!waiting) return;
    [center() getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *now) {
        if (now.authorizationStatus != UNAuthorizationStatusAuthorized) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            void (^set)(void) = waiting;
            waiting = nil;
            if (set) set();
        });
    }];
}

void tood_mac_start(void) {
    replies = [NSMutableArray new];
    watchMouse();
    notes = [TooDNotes new];
    center().delegate = notes;
    // Without this macOS slows the app down until it no longer syncs while the window is closed. The Mac may still sleep.
    awake = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:@"Syncing tasks"];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { (void)note; retry(); }];
}

bool tood_mac_visible(void) {
    NSWindow *w = mainWindow();
    return !w || w.visible;
}

bool tood_mac_wanted(void) {
    takeOver();
    BOOL yes = wanted;
    wanted = NO;
    return yes;
}

// The setting itself: the app's own appearance follows the look chosen in TooD.
bool tood_mac_dark(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"];
}

uint64_t tood_mac_load(uint8_t *out, size_t len) {
    NSError *error = nil;
    NSData *all = [NSData dataWithContentsOfURL:file() options:0 error:&error];
    if (all) return copy(all, out, len);
    if (error.code == NSFileReadNoSuchFileError) return 0;
    // Not a list, so the app says it could not be read and never saves over it.
    return copy([@"unreadable" dataUsingEncoding:NSUTF8StringEncoding], out, len);
}

// The list holds the key to the server, so only this user may read it.
bool tood_mac_save(const uint8_t *json, size_t len) {
    NSURL *to = file();
    NSFileManager *files = NSFileManager.defaultManager;
    [files createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *fresh = [to URLByAppendingPathExtension:@"new"];
    [files removeItemAtURL:fresh error:nil];
    if (![files createFileAtPath:fresh.path contents:[NSData dataWithBytes:json length:len] attributes:@{NSFilePosixPermissions: @0600}]) return false;
    return rename(fresh.fileSystemRepresentation, to.fileSystemRepresentation) == 0;
}

uint64_t tood_mac_reply(uint8_t *out, size_t len) {
    NSData *first = replies.firstObject;
    uint64_t n = copy(first, out, len);
    if (first && n <= len) [replies removeObjectAtIndex:0];
    return n;
}

uint64_t tood_mac_tapped(uint8_t *out, size_t len) {
    uint64_t n = copy([tapped dataUsingEncoding:NSUTF8StringEncoding], out, len);
    if (n <= len) tapped = nil;
    return n;
}

// The mouse dragging a row, as "step x y" (drag.blood). Blood gets the same events and is not disturbed.
static NSMutableArray<NSString *> *drags;

static void watchMouse(void) {
    drags = [NSMutableArray new];
    static NSPoint down;
    static BOOL pressed, dragging;
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                          handler:^NSEvent *(NSEvent *e) {
        NSView *page = e.window.contentView;
        if (!page || e.window != mainWindow()) return e;
        NSPoint p = [page convertPoint:e.locationInWindow fromView:nil];
        if (!page.isFlipped) p.y = page.bounds.size.height - p.y;
        NSString *(^say)(int, NSPoint) = ^(int step, NSPoint at) { return [NSString stringWithFormat:@"%d %ld %ld", step, lround(at.x), lround(at.y)]; };
        if (e.type == NSEventTypeLeftMouseDown) { down = p; pressed = YES; dragging = NO; }
        else if (e.type == NSEventTypeLeftMouseDragged && pressed) {
            if (!dragging && hypot(p.x - down.x, p.y - down.y) > 6) { dragging = YES; [drags addObject:say(0, down)]; }
            // Only the latest place counts.
            if ([drags.lastObject hasPrefix:@"1"]) [drags removeLastObject];
            if (dragging) [drags addObject:say(1, p)];
        } else if (e.type == NSEventTypeLeftMouseUp) {
            if (dragging) [drags addObject:say(2, p)];
            pressed = dragging = NO;
        }
        return e;
    }];
}

uint64_t tood_mac_drag(uint8_t *out, size_t len) {
    uint64_t n = copy([drags.firstObject dataUsingEncoding:NSUTF8StringEncoding], out, len);
    if (n && n <= len) [drags removeObjectAtIndex:0];
    return n;
}

static void answer(NSInteger status, NSData *body) {
    NSMutableData *reply = [[[NSString stringWithFormat:@"%03ld", (long)status] dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
    if (body) [reply appendData:body];
    dispatch_async(dispatch_get_main_queue(), ^{ [replies addObject:reply]; });
}

void tood_mac_send(const uint8_t *request, size_t len) {
    NSDictionary *box = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:request length:len] options:0 error:nil];
    NSURL *url = [NSURL URLWithString:box[@"url"] ?: @""];
    if (!url) { answer(0, nil); return; }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10];
    r.HTTPMethod = @"POST";
    r.HTTPBody = [box[@"body"] dataUsingEncoding:NSUTF8StringEncoding];
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:[@"Bearer " stringByAppendingString:box[@"token"] ?: @""] forHTTPHeaderField:@"Authorization"];
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        answer(error ? 0 : ((NSHTTPURLResponse *)response).statusCode, error ? nil : data);
    }] resume];
}

// The day number names a calendar date; the time is local, wherever the Mac is then.
static UNCalendarNotificationTrigger *on(double number, NSInteger minute) {
    NSCalendar *utc = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    utc.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDateComponents *at = [utc components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                  fromDate:[NSDate dateWithTimeIntervalSince1970:number * 86400]];
    at.hour = minute / 60;
    at.minute = minute % 60;
    return [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:at repeats:NO];
}

// macOS keeps the number and shows the notifications even if the app is closed.
static void schedule(NSArray<NSDictionary *> *list, NSArray<NSNumber *> *counts) {
    [center() removeAllPendingNotificationRequests];
    [center() setBadgeCount:counts[1].integerValue withCompletionHandler:nil];
    // A notification with nothing but a number changes the icon at midnight without a sound or a banner.
    for (NSUInteger i = 2; i < counts.count; i++) {
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.badge = counts[i];
        NSString *name = [NSString stringWithFormat:@"count-%lu", (unsigned long)i];
        [center() addNotificationRequest:[UNNotificationRequest requestWithIdentifier:name content:content
                                                                              trigger:on(counts[0].doubleValue + i - 1, 0)] withCompletionHandler:nil];
    }
    for (NSDictionary *one in list) {
        UNCalendarNotificationTrigger *when = on([one[@"day"] doubleValue], [one[@"minute"] integerValue]);
        if (!when.nextTriggerDate) continue;
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = one[@"title"];
        content.body = one[@"about"];
        content.sound = UNNotificationSound.defaultSound;
        [center() addNotificationRequest:[UNNotificationRequest requestWithIdentifier:[one[@"id"] stringValue] content:content trigger:when]
                   withCompletionHandler:nil];
    }
}

// `numbers` is the day, then the count for that day and each one after it.
void tood_mac_remind(const uint8_t *json, size_t len, const int32_t *numbers, size_t many) {
    if (many < 2) return;
    NSMutableArray<NSNumber *> *counts = [NSMutableArray new];
    BOOL any = NO;
    for (size_t i = 0; i < many; i++) { [counts addObject:@(numbers[i])]; any = any || (i && numbers[i]); }
    NSApp.dockTile.badgeLabel = numbers[1] ? counts[1].stringValue : nil;
    BOOL numberNow = numbers[1] != 0;
    NSData *latest = [NSData dataWithBytes:json length:len];
    NSArray *list = [NSJSONSerialization JSONObjectWithData:latest options:0 error:nil];
    asked = latest;
    if (!list.count && !any) {
        waiting = nil;
        [center() removeAllPendingNotificationRequests];
        [center() setBadgeCount:0 withCompletionHandler:nil];
        return;
    }
    // macOS asks the person only the first time.
    [center() requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge
                            completionHandler:^(BOOL granted, NSError *error) {
        if (!granted) NSLog(@"Reminders and the number on the icon are off: %@", error);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (asked != latest) return;
            void (^set)(void) = ^{
                // Set again, as macOS drops the label while notifications are off.
                NSApp.dockTile.badgeLabel = nil;
                NSApp.dockTile.badgeLabel = numberNow ? counts[1].stringValue : nil;
                schedule(list, counts);
            };
            waiting = granted ? nil : set;
            if (granted) set();
        });
    }];
}
