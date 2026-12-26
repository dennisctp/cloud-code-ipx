// Optional add-on for the home screen (SpringBoard), needs a tweak loader such as ElleKit: the widget's round arrow then
// works without opening the app. Widgets of iOS 16 can only ask the home screen to open their app; this catches that request
// for cloudcode://refresh, asks the core for new limits instead, and leaves every other tap alone.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <unistd.h>

static NSString *Token(void) { return [[NSString stringWithContentsOfFile:@"/var/jb/var/mobile/cloud-code-ipx/data/token" encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
static int Connect(void) {
    int s = socket(AF_INET, SOCK_STREAM, 0), on = 1; struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(8790), .sin_addr = {htonl(INADDR_LOOPBACK)}}; struct timeval t = {60, 0};
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on); setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t); if (connect(s, (void *)&a, sizeof a)) { close(s); return -1; } return s;
}
static void Refresh(void) {          // the core asks, and has the widget drawn again when it begins and when it is done
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *body = @"{\"type\":\"Claude Code\",\"call\":\"refresh\"}"; int s = Connect(); if (s < 0) return;
        NSData *d = [[NSString stringWithFormat:@"POST /io HTTP/1.1\r\nHost: 127.0.0.1:8790\r\nAuthorization: Bearer %@\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n%@", Token(), (unsigned long)body.length, body] dataUsingEncoding:NSUTF8StringEncoding];
        char b[512]; ssize_t n = write(s, d.bytes, d.length) == (ssize_t)d.length ? read(s, b, sizeof b) : -1; os_log(OS_LOG_DEFAULT, "cloudcode refresh: %{public}s", n > 12 && !strncmp(b + 9, "200", 3) ? "done" : "failed"); close(s);
    });
}
static BOOL IsOurs(id action) {
    for (NSString *k in @[@"url", @"URL"]) if ([action respondsToSelector:NSSelectorFromString(k)]) { id u = [action valueForKey:k]; if ([u isKindOfClass:NSURL.class]) return [[u scheme] isEqual:@"cloudcode"] && [[u host] isEqual:@"refresh"]; }
    return [[action description] containsString:@"cloudcode://refresh"];
}
static void (*was)(id, SEL, id, id);
static void now(id me, SEL c, id host, id action) {
    BOOL ours = NO; @try { ours = IsOurs(action); } @catch (id e) {}
    if (!ours) return was(me, c, host, action);
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred]; Refresh();
}
__attribute__((constructor)) static void Begin(void) {
    @autoreleasepool {
        Method m = class_getInstanceMethod(NSClassFromString(@"SBHIconManager"), NSSelectorFromString(@"widgetHostViewController:requestsLaunchWithAction:"));
        if (m && !strcmp(method_getTypeEncoding(m), "v32@0:8@16@24")) was = (void *)method_setImplementation(m, (IMP)now);
        int s = Connect(); os_log(OS_LOG_DEFAULT, "cloudcode add-on: method %d, token %d, core %d", was != NULL, Token().length > 0, s >= 0); if (s >= 0) close(s);
    }
}
