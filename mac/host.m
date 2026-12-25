// The Mac side of TooD: the saved list, the server and notifications. Blood calls these from the main thread.
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>

static NSMutableArray<NSData *> *replies;
static NSString *tapped;
static NSData *asked;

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
    (void)center; (void)note;
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound | UNNotificationPresentationOptionList);
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))done {
    (void)center;
    NSString *task = response.notification.request.identifier;
    dispatch_async(dispatch_get_main_queue(), ^{ tapped = task; [NSApp activateIgnoringOtherApps:YES]; });
    done();
}
@end

static TooDNotes *notes;

// Notifications need an app bundle; a bare program would crash asking for them.
static UNUserNotificationCenter *center(void) {
    return NSBundle.mainBundle.bundleIdentifier ? UNUserNotificationCenter.currentNotificationCenter : nil;
}

void tood_mac_start(void) {
    replies = [NSMutableArray new];
    notes = [TooDNotes new];
    center().delegate = notes;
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

static void schedule(NSArray<NSDictionary *> *list) {
    [center() removeAllPendingNotificationRequests];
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

void tood_mac_remind(const uint8_t *json, size_t len, uint64_t count) {
    NSApp.dockTile.badgeLabel = count ? [NSString stringWithFormat:@"%llu", count] : nil;
    NSData *latest = [NSData dataWithBytes:json length:len];
    NSArray *list = [NSJSONSerialization JSONObjectWithData:latest options:0 error:nil];
    asked = latest;
    if (!list.count) { [center() removeAllPendingNotificationRequests]; return; }
    // macOS asks the person only the first time.
    [center() requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge
                            completionHandler:^(BOOL granted, NSError *error) {
        if (!granted) { NSLog(@"Reminders are off: %@", error); return; }
        dispatch_async(dispatch_get_main_queue(), ^{ if (asked == latest) schedule(list); });
    }];
}
