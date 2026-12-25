// The widget shows the sessions' states; this asks iOS to draw it again.
@interface CHSTimelineController : NSObject
- (instancetype)initWithExtensionBundleIdentifier:(NSString *)b kind:(NSString *)k;
- (id)reloadTimeline;
@end
static void RedrawWidget(void) { dlopen("/System/Library/PrivateFrameworks/ChronoServices.framework/ChronoServices", RTLD_LAZY); { CHSTimelineController *c = [[NSClassFromString(@"CHSTimelineController") alloc] initWithExtensionBundleIdentifier:@"com.cloudcodeipx.app.widget" kind:@"sessions"]; if ([c respondsToSelector:@selector(reloadTimeline)]) [c reloadTimeline]; } }
