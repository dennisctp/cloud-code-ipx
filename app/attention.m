// The program "Attention" beside the app: started by the core, so it also works when the app is closed.
//   Attention --attention {json}   sound, vibration, banner        Attention --redraw   have the widget drawn again
// It is a program of its own because it needs com.apple.private.usernotifications.bundle-identifiers to post for the app.
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UserNotifications/UserNotifications.h>
#import <dlfcn.h>
#import "redraw.h"
@interface UNUserNotificationCenter (Private)
- (instancetype)initWithBundleIdentifier:(NSString *)b;
@end
static int Attention(NSString *json) {
    RedrawWidget();
    NSDictionary *m = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]; if (!m) return 2;
    __block int left = 0; __block SystemSoundID s = 0; NSString *tone = m[@"tone"]; void (^ended)(void) = ^{ dispatch_async(dispatch_get_main_queue(), ^{ left--; }); };
    if (tone.length && AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:tone], &s) == 0) { left++; AudioServicesPlaySystemSoundWithCompletion(s, ended); }
    if ([m[@"rumble"] boolValue]) { left++; AudioServicesPlaySystemSoundWithCompletion(kSystemSoundID_Vibrate, ended); }
    if ([m[@"banner"] boolValue]) @try {
        UNMutableNotificationContent *n = [UNMutableNotificationContent new]; n.title = m[@"title"] ?: @""; n.body = m[@"body"] ?: @""; n.userInfo = @{@"session": m[@"session"] ?: @""}; left++;
        [[[UNUserNotificationCenter alloc] initWithBundleIdentifier:@"com.cloudcodeipx.app"] addNotificationRequest:[UNNotificationRequest requestWithIdentifier:[@"s" stringByAppendingString:m[@"session"] ?: @""] content:n trigger:nil] withCompletionHandler:^(NSError *e) { if (e) fprintf(stderr, "banner: %s\n", e.localizedDescription.UTF8String); ended(); }];
    } @catch (NSException *e) { fprintf(stderr, "banner: %s\n", e.reason.UTF8String); left--; }
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];         // a long ringtone is cut off after 10 seconds
    while (left > 0 && end.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
    if (s) AudioServicesDisposeSystemSoundID(s); return 0;
}
int main(int c, char **v) { @autoreleasepool {
    if (c == 2 && !strcmp(v[1], "--redraw")) { RedrawWidget(); [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]]; return 0; }
    return c == 3 && !strcmp(v[1], "--attention") ? Attention(@(v[2])) : 2;
} }
