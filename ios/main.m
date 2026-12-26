#import "BloodViewController.h"
#import "BloodApp.h"
#import <BackgroundTasks/BackgroundTasks.h>
#import <UserNotifications/UserNotifications.h>

// BloodViewController keeps its view and app handle private; these are the parts sync needs.
@interface UIView (TooDSync)
- (BOOL)send:(uint32_t)kind mods:(uint32_t)mods a:(int32_t)a b:(int32_t)b text:(NSData *)text;
@end

enum { SyncAsk = 7001, SyncReply = 7002, OpenTask = 7003, Look = 7004, Glass = 7006, Tab = 7007, Add = 7008, Top = 7009, Pull = 7010, Hold = 7011 };

// Turns Blood's list (reminders.blood) into notifications. iOS shows them even if the app is closed.
@interface Reminders : NSObject <UNUserNotificationCenterDelegate>
@property(nonatomic, weak) UIView *surface;
@property(nonatomic) NSData *set;
@property(nonatomic) NSString *tapped;
@end

@implementation Reminders
- (void)update {
    if (self.tapped && [self.surface send:OpenTask mods:0 a:0 b:0 text:[self.tapped dataUsingEncoding:NSUTF8StringEncoding]]) self.tapped = nil;
    [self updateFrom:[[self.surface valueForKey:@"handle"] unsignedLongLongValue]];
}
- (void)updateFrom:(uint64_t)handle {
    if (!handle) return;
    NSMutableData *out = [NSMutableData dataWithLength:64 << 10];
    uint64_t n = tood_ios_reminders(handle, out.mutableBytes, out.length);
    if (n > out.length) {
        out.length = n;
        n = tood_ios_reminders(handle, out.mutableBytes, out.length);
    }
    out.length = n;
    NSArray *list = [NSJSONSerialization JSONObjectWithData:out options:0 error:nil];
    int32_t counts[9] = {0};
    if (!tood_ios_counts(handle, counts, 9)) return;
    [out appendBytes:counts length:sizeof counts];
    if ([out isEqualToData:self.set]) return;
    self.set = out;
    NSMutableArray *numbers = [NSMutableArray new];
    BOOL any = NO;
    for (int i = 0; i < 9; i++) { [numbers addObject:@(counts[i])]; any = any || (i && counts[i]); }
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    if (!list.count && !any) {
        [center removeAllPendingNotificationRequests];
        [center setBadgeCount:0 withCompletionHandler:nil];
        return;
    }
    // iOS asks the person only the first time.
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge
                          completionHandler:^(BOOL granted, NSError *error) {
        if (!granted) { NSLog(@"Reminders are off: %@", error); return; }
        dispatch_async(dispatch_get_main_queue(), ^{ if (self.set == out) [self schedule:list counts:numbers]; });
    }];
}
// The day number names a calendar date; the time is local, wherever the phone is then.
+ (UNCalendarNotificationTrigger *)on:(double)number at:(NSInteger)minute {
    NSCalendar *utc = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    utc.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDate *day = [NSDate dateWithTimeIntervalSince1970:number * 86400];
    NSDateComponents *at = [utc components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:day];
    at.hour = minute / 60;
    at.minute = minute % 60;
    return [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:at repeats:NO];
}
- (void)schedule:(NSArray *)list counts:(NSArray<NSNumber *> *)counts {
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center removeAllPendingNotificationRequests];
    [center setBadgeCount:counts[1].integerValue withCompletionHandler:nil];
    // A notification with nothing but a number changes the icon at midnight without a sound or a banner.
    for (NSUInteger i = 2; i < counts.count; i++) {
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.badge = counts[i];
        [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:[NSString stringWithFormat:@"count-%lu", (unsigned long)i]
            content:content trigger:[Reminders on:counts[0].doubleValue + i - 1 at:0]] withCompletionHandler:nil];
    }
    for (NSDictionary *r in list) {
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = r[@"title"];
        content.body = r[@"about"];
        content.sound = UNNotificationSound.defaultSound;
        [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:[r[@"id"] stringValue] content:content
            trigger:[Reminders on:[r[@"day"] doubleValue] at:[r[@"minute"] integerValue]]] withCompletionHandler:nil];
    }
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done {
    (void)center; (void)notification;
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound | UNNotificationPresentationOptionBadge);
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))done {
    (void)center;
    self.tapped = response.notification.request.identifier;
    [self update];
    done();
}
@end

// A Paste button above the keyboard. Blood draws the text field itself, so iOS's own Paste menu has
// nothing to appear on. Apple's button pastes without asking for permission each time.
@interface PasteBar : UIView
@property(nonatomic, weak) UITextField *field;
@end

@implementation PasteBar
+ (void)addTo:(UIView *)surface {
    for (UIView *v in surface.subviews) {
        if (![v isKindOfClass:UITextField.class]) continue;
        PasteBar *bar = [[PasteBar alloc] initWithFrame:CGRectMake(0, 0, 320, 52)];
        bar.field = (UITextField *)v;
        bar.field.inputAccessoryView = bar;
        return;
    }
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.pasteConfiguration = [[UIPasteConfiguration alloc] initWithTypeIdentifiersForAcceptingClass:NSString.class];
    UIPasteControlConfiguration *look = [UIPasteControlConfiguration new];
    look.displayMode = UIPasteControlDisplayModeIconAndLabel;
    look.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    look.cornerRadius = 8;
    // Neutral, because the accent can be changed in the settings.
    look.baseBackgroundColor = [UIColor colorWithWhite:0.25 alpha:1];
    look.baseForegroundColor = UIColor.whiteColor;
    UIPasteControl *paste = [[UIPasteControl alloc] initWithConfiguration:look];
    paste.target = self;
    paste.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:paste];
    [NSLayoutConstraint activateConstraints:@[
        [paste.trailingAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [paste.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [paste.heightAnchor constraintEqualToConstant:44],
    ]];
    return self;
}
- (void)pasteItemProviders:(NSArray<NSItemProvider *> *)items {
    for (NSItemProvider *item in items) {
        if (![item canLoadObjectOfClass:NSString.class]) continue;
        [item loadObjectOfClass:NSString.class completionHandler:^(NSString *text, NSError *error) {
            if (!text) { NSLog(@"Paste failed: %@", error); return; }
            // The field has one line.
            NSArray *lines = [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
            dispatch_async(dispatch_get_main_queue(), ^{ [self.field insertText:[lines componentsJoinedByString:@" "]]; });
        }];
        return;
    }
}
@end

// Carries bytes between Blood and the server. Blood decides when and what (sync.blood).
@interface Sync : NSObject
@property(nonatomic, weak) UIView *surface;
@property(nonatomic) NSURL *file;
@property(nonatomic) NSTimer *timer;
@property(nonatomic) Reminders *reminders;
@property(nonatomic) BOOL busy;
@property(nonatomic, copy) void (^after)(void);
@end

static NSString *const BackgroundSync = @"com.tood.sync";

@implementation Sync
+ (Sync *)shared {
    static Sync *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        one = [Sync new];
        one.reminders = [Reminders new];
        NSURL *dir = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                                                 appropriateForURL:nil create:YES error:nil];
        one.file = [dir URLByAppendingPathComponent:@"todo.json"];
    });
    return one;
}
- (uint64_t)handle { return [[self.surface valueForKey:@"handle"] unsignedLongLongValue]; }
static uint64_t now(void) { return (uint64_t)(CACurrentMediaTime() * 1e9); }
- (void)start {
    [self.timer invalidate];
    __weak Sync *me = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) { (void)t; [me ask]; }];
    [self ask];
}
- (void)stop { [self.reminders update]; [self.timer invalidate]; self.timer = nil; }
- (void)ask {
    [self.reminders update];
    if (self.busy || ![self.surface send:SyncAsk mods:0 a:0 b:0 text:nil]) return;
    [self post:self.handle then:^(NSData *reply) {
        // The app may have left the screen since.
        if (![self.surface send:SyncReply mods:0 a:0 b:0 text:reply]) [self take:reply into:self.handle];
    }];
}
// A sync with nothing on the screen: when the app is left, and when iOS wakes it for a moment.
- (void)away:(void (^)(void))done {
    if (self.busy) { self.after = done; return; }
    uint64_t open = self.handle, handle = open;
    if (!open) {
        // iOS started the app without a screen. An unreadable file must not be replaced.
        NSData *saved = [NSData dataWithContentsOfURL:self.file];
        if (saved.length) handle = blood_ios_open(saved.bytes, saved.length);
        if (!handle) { done(); return; }
    }
    tood_ios_sync(handle, now(), NULL, 0);
    [self post:handle then:^(NSData *reply) {
        // If the app was opened meanwhile, it has its own copy of the list and syncs that.
        if (reply && (open || !self.handle)) {
            [self take:reply into:handle];
            [self.reminders updateFrom:handle];
        }
        if (!open) blood_ios_close(handle);
        done();
    }];
}
- (void)take:(NSData *)reply into:(uint64_t)handle {
    if (!handle || !reply || !tood_ios_sync(handle, now(), reply.bytes, reply.length)) return;
    NSMutableData *all = [NSMutableData dataWithLength:64 << 10];
    uint64_t n = blood_ios_snapshot(handle, all.mutableBytes, all.length);
    if (n > all.length) {
        all.length = n;
        n = blood_ios_snapshot(handle, all.mutableBytes, all.length);
    }
    if (!n || n > all.length) return;
    all.length = n;
    [all writeToURL:self.file options:NSDataWritingAtomic error:nil];
}
// Sends what Blood prepared. `then` gets the status in three digits and the body, or nil if there was nothing to send.
- (void)post:(uint64_t)handle then:(void (^)(NSData *reply))then {
    NSMutableData *out = [NSMutableData dataWithLength:8 << 20];
    uint64_t n = handle ? tood_ios_outbox(handle, out.mutableBytes, out.length) : 0;
    if (!n || n > out.length) { then(nil); return; }
    out.length = n;
    NSDictionary *box = [NSJSONSerialization JSONObjectWithData:out options:0 error:nil];
    NSURL *url = [NSURL URLWithString:box[@"url"] ?: @""];
    if (!url) { then([@"000" dataUsingEncoding:NSASCIIStringEncoding]); return; }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    r.HTTPMethod = @"POST";
    r.HTTPBody = [box[@"body"] dataUsingEncoding:NSUTF8StringEncoding];
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:[@"Bearer " stringByAppendingString:box[@"token"]] forHTTPHeaderField:@"Authorization"];
    self.busy = YES;
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = error ? 0 : ((NSHTTPURLResponse *)response).statusCode;
        NSMutableData *reply = [[[NSString stringWithFormat:@"%03ld", (long)status] dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
        if (!error && data) [reply appendData:data];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            then(reply);
            void (^after)(void) = self.after;
            self.after = nil;
            // What changed while that request was on its way still has to go.
            if (after) [self away:after];
        });
    }] resume];
}
// iOS picks the moment, by how often the app is used.
- (void)plan {
    BGAppRefreshTaskRequest *r = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:BackgroundSync];
    r.earliestBeginDate = [NSDate dateWithTimeIntervalSinceNow:15 * 60];
    NSError *error = nil;
    if (![BGTaskScheduler.sharedScheduler submitTaskRequest:r error:&error]) NSLog(@"No background sync: %@", error);
}
- (void)woken:(BGTask *)task {
    [self plan];
    __block BOOL over = NO;
    void (^finish)(BOOL) = ^(BOOL ok) { if (!over) { over = YES; [task setTaskCompletedWithSuccess:ok]; } };
    task.expirationHandler = ^{ dispatch_async(dispatch_get_main_queue(), ^{ finish(NO); }); };
    [self away:^{ finish(YES); }];
}
- (void)leave {
    UIApplication *app = UIApplication.sharedApplication;
    __block UIBackgroundTaskIdentifier time = UIBackgroundTaskInvalid;
    void (^end)(void) = ^{
        if (time == UIBackgroundTaskInvalid) return;
        [app endBackgroundTask:time];
        time = UIBackgroundTaskInvalid;
    };
    time = [app beginBackgroundTaskWithName:@"sync" expirationHandler:end];
    [self away:end];
    [self plan];
}
@end

// Blood's numbers for a scroll, and for letting go of what is under the finger (UI_EV_BLUR).
enum { ScrollEvent = 6, BlurEvent = 12 };
// Blood takes places and distances in 1/16 points.
static int32_t sixteenths(CGFloat x) { return (int32_t)lround(x * 16); }

// Holding a task picks it up, and it then follows the finger (drag.blood).
@interface Lift : UILongPressGestureRecognizer <UIGestureRecognizerDelegate>
@property(nonatomic) UIImpactFeedbackGenerator *tick;
@end

@implementation Lift
+ (void)on:(UIView *)surface {
    Lift *l = [[Lift alloc] initWithTarget:nil action:nil];
    [l addTarget:l action:@selector(moved)];
    l.minimumPressDuration = 0.35;
    l.delegate = l;
    l.tick = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [surface addGestureRecognizer:l];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    uint64_t handle = [[self.view valueForKey:@"handle"] unsignedLongLongValue];
    CGPoint p = [g locationInView:self.view];
    return handle && tood_ios_row(handle, sixteenths(p.x), sixteenths(p.y));
}
- (void)moved {
    CGPoint p = [self locationInView:self.view];
    uint32_t step = 3;
    if (self.state == UIGestureRecognizerStateBegan) { step = 0; [self.tick impactOccurred]; }
    else if (self.state == UIGestureRecognizerStateChanged) step = 1;
    else if (self.state == UIGestureRecognizerStateEnded) step = 2;
    [(id)self.view send:Hold mods:step a:sixteenths(p.x) b:sixteenths(p.y) text:nil];
}
@end

// iOS's own scrolling: momentum, the bounce at the ends, a touch that stops it. Blood's view only follows a
// finger. This scroll view shows nothing; its gesture sits on Blood's view, and once a frame its offset
// goes to the list under the finger.
@interface Glide : UIScrollView <UIScrollViewDelegate>
@property(nonatomic, weak) UIView *surface;
@property(nonatomic) CADisplayLink *link;
@property(nonatomic) CGPoint at;
// The list is pulled down far enough to sync, and what to do then.
@property(nonatomic) BOOL far;
@property(nonatomic, copy) void (^pulled)(void);
@end

@implementation Glide
+ (Glide *)on:(UIView *)surface {
    Glide *g = [Glide new];
    g.surface = surface;
    g.delegate = g;
    g.alwaysBounceVertical = YES;
    g.showsVerticalScrollIndicator = NO;
    g.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    g.frame = surface.superview.bounds;
    [surface.superview insertSubview:g belowSubview:surface];
    [surface addGestureRecognizer:g.panGestureRecognizer];
    g.link = [CADisplayLink displayLinkWithTarget:g selector:@selector(frame:)];
    g.link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    g.link.paused = YES;
    [g.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return g;
}
// Offset, end and height of the list under the finger, in points.
- (BOOL)read:(CGFloat *)list {
    uint64_t handle = [[self.surface valueForKey:@"handle"] unsignedLongLongValue];
    int32_t out[3];
    if (!handle || !tood_ios_scroll(handle, (int32_t)(self.at.x * 64), (int32_t)(self.at.y * 64), out, 3)) return NO;
    for (int i = 0; i < 3; i++) list[i] = out[i] / 64.0;
    return YES;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != self.panGestureRecognizer) return YES;
    // Dragging in the text field moves its caret.
    if ([[self.surface valueForKey:@"controlDrag"] boolValue]) return NO;
    self.at = [g locationInView:self.surface];
    CGFloat list[3];
    if (![self read:list]) return NO;
    self.frame = CGRectMake(0, 0, self.surface.bounds.size.width, list[2]);
    self.contentSize = CGSizeMake(self.frame.size.width, list[2] + list[1]);
    self.contentOffset = CGPointMake(0, list[0]);
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g == self.panGestureRecognizer && self.decelerating) {
        // This touch stops the list and does nothing else; one beside the list works as always.
        [self setContentOffset:self.contentOffset animated:NO];
        CGPoint p = self.at = [touch locationInView:self.surface];
        CGFloat list[3];
        if ([self read:list]) dispatch_async(dispatch_get_main_queue(), ^{
            [self.surface send:BlurEvent mods:0 a:sixteenths(p.x) b:sixteenths(p.y) text:nil];
        });
    }
    return YES;
}
// Blood bands a pull past the end by itself; this is the pull that its band turns into `y`.
static CGFloat pull(CGFloat y, CGFloat end, CGFloat height) {
    CGFloat past = y < 0 ? -y : y > end ? y - end : 0;
    if (past <= 0 || height <= 0) return y;
    CGFloat raw = (1 / (1 - MIN(past / height, 0.95)) - 1) * height / 0.55;
    return y < 0 ? -raw : end + raw;
}
- (void)frame:(CADisplayLink *)link {
    (void)link;
    CGFloat list[3];
    if (![self read:list]) return;
    // Longer lists grow while they scroll.
    CGFloat whole = list[2] + list[1];
    if (fabs(self.contentSize.height - whole) > 0.5) self.contentSize = CGSizeMake(self.frame.size.width, whole);
    CGFloat by = pull(list[0], list[1], list[2]) - pull(self.contentOffset.y, list[1], list[2]);
    if (sixteenths(by)) [self.surface send:ScrollEvent mods:0 a:0 b:sixteenths(by) text:nil];
    BOOL far = self.tracking && list[0] <= 0.5 && self.contentOffset.y < -70;
    if (far != self.far) {
        self.far = far;
        if (far) [[UIImpactFeedbackGenerator new] impactOccurred];
        [self.surface send:Pull mods:0 a:far b:0 text:NSData.data];
    }
    if (!self.dragging && !self.decelerating) self.link.paused = YES;
}
- (void)scrollViewDidEndDragging:(UIScrollView *)v willDecelerate:(BOOL)more {
    (void)v; (void)more;
    if (!self.far) return;
    self.far = NO;
    [self.surface send:Pull mods:0 a:2 b:0 text:NSData.data];
    if (self.pulled) self.pulled();
}
// A tap on the status bar. Blood moves the list, as for a tap on the page's name.
- (BOOL)scrollViewShouldScrollToTop:(UIScrollView *)v {
    (void)v;
    [self.surface send:Top mods:0 a:0 b:0 text:NSData.data];
    return NO;
}
- (void)scrollViewDidScroll:(UIScrollView *)v { (void)v; if (self.dragging || self.decelerating) self.link.paused = NO; }
@end

// iOS's own Liquid Glass for the menu and the add button, over Blood's lists. Blood says what they show
// (TooD.chrome); a tap goes back to it as an event.
API_AVAILABLE(ios(26.0))
@interface GlassMenu : NSObject <UITabBarDelegate>
@property(nonatomic, weak) UIView *surface;
@property(nonatomic) UITabBar *bar;
@property(nonatomic) UIButton *add;
@property(nonatomic) UIImage *plus;
@property(nonatomic) uint32_t shown;
@end

@implementation GlassMenu
// The strokes of icons.blood, on the same 24 point grid.
+ (UIImage *)icon:(NSArray<NSArray<NSNumber *> *> *)lines circle:(CGRect)circle size:(CGFloat)pt {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(pt, pt)];
    UIImage *image = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextScaleCTM(c.CGContext, pt / 24, pt / 24);
        UIBezierPath *path = [UIBezierPath bezierPath];
        for (NSArray<NSNumber *> *l in lines) {
            [path moveToPoint:CGPointMake(l[0].doubleValue, l[1].doubleValue)];
            [path addLineToPoint:CGPointMake(l[2].doubleValue, l[3].doubleValue)];
        }
        if (!CGRectIsEmpty(circle)) [path appendPath:[UIBezierPath bezierPathWithOvalInRect:circle]];
        path.lineWidth = 1.75;
        path.lineCapStyle = kCGLineCapRound;
        [UIColor.blackColor setStroke];
        [path stroke];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
- (void)build {
    UIView *page = self.surface.superview;
    NSArray *icons = @[
        [GlassMenu icon:@[@[@3.5, @6, @5.5, @6], @[@9, @6, @20.5, @6], @[@3.5, @12, @5.5, @12], @[@9, @12, @16.5, @12],
                          @[@3.5, @18, @5.5, @18], @[@9, @18, @20.5, @18]] circle:CGRectZero size:24],
        [GlassMenu icon:@[@[@4, @6, @20, @6], @[@20, @6, @20, @20], @[@20, @20, @4, @20], @[@4, @20, @4, @6], @[@4, @11, @20, @11],
                          @[@8.5, @3.5, @8.5, @8], @[@15.5, @3.5, @15.5, @8]] circle:CGRectZero size:24],
        [GlassMenu icon:@[@[@4, @4, @20, @4], @[@20, @4, @20, @10.5], @[@20, @10.5, @4, @10.5], @[@4, @10.5, @4, @4],
                          @[@4, @13, @20, @13], @[@20, @13, @20, @19.5], @[@20, @19.5, @4, @19.5], @[@4, @19.5, @4, @13]] circle:CGRectZero size:24],
        [GlassMenu icon:@[@[@15, @15, @20, @20]] circle:CGRectMake(4.5, 4.5, 12, 12) size:24],
    ];
    NSArray *names = @[@"Today", @"Upcoming", @"Projects", @"Search"];
    NSMutableArray *items = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) [items addObject:[[UITabBarItem alloc] initWithTitle:names[i] image:icons[i] tag:i]];
    self.bar = [UITabBar new];
    self.bar.items = items;
    self.bar.delegate = self;

    UIButtonConfiguration *glass = [UIButtonConfiguration prominentGlassButtonConfiguration];
    self.plus = [GlassMenu icon:@[@[@12, @5, @12, @19], @[@5, @12, @19, @12]] circle:CGRectZero size:28];
    glass.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    __weak GlassMenu *me = self;
    self.add = [UIButton buttonWithConfiguration:glass primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
        (void)a;
        [me.surface send:Add mods:0 a:0 b:0 text:NSData.data];
        [me update];
    }]];
    self.add.accessibilityLabel = @"Add a task";
    for (UIView *v in @[self.bar, self.add]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [page addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.bar.leadingAnchor constraintEqualToAnchor:page.leadingAnchor],
        [self.bar.trailingAnchor constraintEqualToAnchor:page.trailingAnchor],
        [self.bar.bottomAnchor constraintEqualToAnchor:page.bottomAnchor],
        [self.add.widthAnchor constraintEqualToConstant:58],
        [self.add.heightAnchor constraintEqualToConstant:58],
        [self.add.trailingAnchor constraintEqualToAnchor:page.safeAreaLayoutGuide.trailingAnchor constant:-20],
        [self.add.bottomAnchor constraintEqualToAnchor:self.bar.topAnchor constant:-10],
    ]];
}
- (void)update {
    uint64_t handle = [[self.surface valueForKey:@"handle"] unsignedLongLongValue];
    if (!handle) return;
    uint32_t now = tood_ios_chrome(handle);
    if (now == self.shown) return;
    self.shown = now;
    BOOL glass = now & 4, menu = now & 8, add = now & 16;
    if (glass && !self.bar) [self build];
    // Under the menu the lists run to the edge of the screen; a popup stops above the home indicator.
    self.surface.superview.keyboardLayoutGuide.usesBottomSafeArea = !menu;
    self.bar.selectedItem = self.bar.items[now & 3];
    if (glass) {
        UIColor *accent = [UIColor colorWithRed:(now >> 24) / 255.0 green:(now >> 16 & 255) / 255.0 blue:(now >> 8 & 255) / 255.0 alpha:1];
        self.bar.tintColor = accent;
        UIButtonConfiguration *c = self.add.configuration;
        c.baseBackgroundColor = accent;
        // The accents of the dark look are light, and need a dark plus.
        BOOL light = (now >> 24) + (now >> 16 & 255) + (now >> 8 & 255) > 384;
        UIColor *ink = light ? [UIColor colorWithRed:27 / 255.0 green:38 / 255.0 blue:37 / 255.0 alpha:1] : UIColor.whiteColor;
        // Glass picks its own color for a template image.
        c.image = [self.plus imageWithTintColor:ink renderingMode:UIImageRenderingModeAlwaysOriginal];
        self.add.configuration = c;
    }
    self.bar.userInteractionEnabled = menu;
    self.add.userInteractionEnabled = add;
    self.bar.accessibilityElementsHidden = !menu;
    self.add.accessibilityElementsHidden = !add;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.2 animations:^{
        self.bar.alpha = menu ? 1 : 0;
        self.add.alpha = add ? 1 : 0;
    }];
}
- (void)tabBar:(UITabBar *)bar didSelectItem:(UITabBarItem *)item {
    (void)bar;
    [self.surface send:Tab mods:0 a:(int32_t)item.tag b:0 text:NSData.data];
    [self update];
}
@end

// The whole native side: one full-screen window showing the Blood view.
// Tells the window when a tap may have changed the look in the settings.
@interface TooDWindow : UIWindow
@property(nonatomic, copy) void (^touched)(void);
@end

@implementation TooDWindow
- (void)sendEvent:(UIEvent *)event {
    [super sendEvent:event];
    if (event.type == UIEventTypeTouches && event.allTouches.anyObject.phase == UITouchPhaseEnded) {
        dispatch_async(dispatch_get_main_queue(), self.touched);
    }
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic) UIWindow *window;
@property(nonatomic) Sync *sync;
@property(nonatomic) id glass;
@property(nonatomic) Glide *glide;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)app; (void)options;
    [BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:BackgroundSync usingQueue:dispatch_get_main_queue()
                                                     launchHandler:^(BGTask *task) { [Sync.shared woken:task]; }];
    return YES;
}
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    (void)session; (void)options;
    TooDWindow *window = [[TooDWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    __weak SceneDelegate *owner = self;
    window.touched = ^{ [owner wear]; };
    self.window = window;
    self.window.rootViewController =
        [[BloodViewController alloc] initWithSnapshotURL:Sync.shared.file];
    [self.window makeKeyAndVisible];
    self.sync = Sync.shared;
    self.sync.surface = [self surfaceIn:self.window.rootViewController.view];
    [PasteBar addTo:self.sync.surface];
    self.glide = [Glide on:self.sync.surface];
    [Lift on:self.sync.surface];
    self.glide.pulled = ^{ [Sync.shared ask]; };
    self.sync.reminders.surface = self.sync.surface;
    UNUserNotificationCenter.currentNotificationCenter.delegate = self.sync.reminders;
    if (@available(iOS 26.0, *)) {
        GlassMenu *glass = [GlassMenu new];
        glass.surface = self.sync.surface;
        self.glass = glass;
        // Enter can close the popup without a touch.
        for (NSNotificationName name in @[UIKeyboardWillShowNotification, UIKeyboardWillHideNotification]) {
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(wear) name:name object:nil];
        }
    }
    [self look];
    __weak SceneDelegate *me = self;
    [self.window registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
                             withHandler:^(id<UITraitEnvironment> e, UITraitCollection *old) { (void)e; (void)old; [me look]; }];
}
// Gives the status bar and the keyboard the look chosen in the settings.
- (void)wear {
    uint64_t handle = [[self.sync.surface valueForKey:@"handle"] unsignedLongLongValue];
    if (!handle) return;
    // Blood's 0, 1 and 2 are UIKit's unspecified, light and dark.
    UIUserInterfaceStyle style = (UIUserInterfaceStyle)tood_ios_look(handle);
    if (self.window.overrideUserInterfaceStyle != style) self.window.overrideUserInterfaceStyle = style;
    if (@available(iOS 26.0, *)) [(GlassMenu *)self.glass update];
    [self guard:tood_ios_privacy(handle)];
}
// Keeps a password out of the keyboard's suggestions and of screen recordings. Enter moves between the
// steps of signing in without a touch, so while that lasts this looks again by itself.
- (void)guard:(uint32_t)privacy {
    UITextField *field = [self.sync.surface valueForKey:@"input"];
    BOOL secret = privacy == 2;
    UITextAutocapitalizationType capitals = privacy ? UITextAutocapitalizationTypeNone : UITextAutocapitalizationTypeSentences;
    if (field.secureTextEntry != secret || field.autocapitalizationType != capitals) {
        field.secureTextEntry = secret;
        field.autocapitalizationType = capitals;
        [field reloadInputViews];
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(wear) object:nil];
    if (privacy) [self performSelector:@selector(wear) withObject:nil afterDelay:0.1];
}
// Tells Blood whether the phone is dark; tried again until the first layout has opened the app.
- (void)look {
    // The scene has the phone's own look, also while `wear` overrides the window's.
    BOOL dark = self.window.windowScene.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if ([self.sync.surface send:Look mods:0 a:0 b:0 text:[dark ? @"1" : @"0" dataUsingEncoding:NSUTF8StringEncoding]]) {
        if (self.glass) [self.sync.surface send:Glass mods:0 a:0 b:0 text:NSData.data];
        [self wear];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self look]; });
}
- (UIView *)surfaceIn:(UIView *)view {
    if ([view respondsToSelector:@selector(send:mods:a:b:text:)]) return view;
    for (UIView *v in view.subviews) { UIView *found = [self surfaceIn:v]; if (found) return found; }
    return nil;
}
- (void)sceneDidBecomeActive:(UIScene *)scene { (void)scene; [self.sync start]; }
- (void)sceneWillResignActive:(UIScene *)scene { (void)scene; [self.sync stop]; }
- (void)sceneDidEnterBackground:(UIScene *)scene { (void)scene; [self.sync leave]; }
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
