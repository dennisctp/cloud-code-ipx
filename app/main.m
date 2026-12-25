// Native screen for the core running on this phone: shows output, sends input.
// It does not know what is behind a session. (No WKWebView: iOS will not start
// WebKit's helper processes for this app on the jailbroken phone.)
#import <UIKit/UIKit.h>
#import <SafariServices/SafariServices.h>
#import <PhotosUI/PhotosUI.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UserNotifications/UserNotifications.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#ifndef HC_DATA
#define HC_DATA @"/var/jb/var/mobile/cloud-code-ipx/data"
#endif
static NSString *const kCore = @"http://127.0.0.1:8790/io";
static NSNotificationName const kChanged = @"changed";      // object: session id, or nil for the list
static const NSUInteger kJoin = 8000;                       // same rule as the core's history

static UIColor *Dyn(int light, int dark) {
    UIColor *(^c)(int) = ^(int h) { return [UIColor colorWithRed:(h >> 16 & 255) / 255. green:(h >> 8 & 255) / 255. blue:(h & 255) / 255. alpha:1]; };
    return [UIColor colorWithDynamicProvider:^(UITraitCollection *t) { return c(t.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light); }];
}
#define BG Dyn(0xf5f6f4, 0x171a19)
#define MINE Dyn(0xdcebe2, 0x24382f)
#define ACCENT Dyn(0x17694a, 0x6cc79c)
#define WARN Dyn(0xa35a00, 0xe5a54b)
static UIColor *StateColor(NSString *s) { return [s isEqual:@"busy"] ? WARN : [s isEqual:@"waiting"] ? ACCENT : UIColor.tertiaryLabelColor; }
static NSString *StateWord(NSString *s) { return [s isEqual:@"busy"] ? @"Working" : [s isEqual:@"waiting"] ? @"Ready" : @"Closed"; }
static NSString *Clean(NSString *t) {        // plain text only: drop terminal codes
    static NSRegularExpression *x; static dispatch_once_t once;
    dispatch_once(&once, ^{ x = [NSRegularExpression regularExpressionWithPattern:@"\\x1b\\][^\\x07\\x1b]*(\\x07|\\x1b\\\\)|\\x1b[\\[(][0-9;?]*[ -/]*[@-~]|[\\x00-\\x08\\x0b-\\x1f\\x7f]" options:0 error:nil]; });
    return [x stringByReplacingMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:@""];
}

#define GREEN Dyn(0x17803d, 0x6fd08c)
#define RED Dyn(0xc62828, 0xff8a80)
#define BLUE Dyn(0x2456b8, 0x8ab4ff)
#define PURPLE Dyn(0x8a3ab9, 0xd6a0ff)
// Settings of this app only; those of the core are in Core.settings.
static NSInteger Pref(NSString *k) { return [NSUserDefaults.standardUserDefaults integerForKey:k]; }     // look: 0 system, 1 light, 2 dark. size: 0 normal, 1 small, 2 large, 3 larger
static CGFloat Scale(void) { CGFloat k[] = {1, .88, 1.15, 1.3}; return k[Pref(@"size") & 3]; }
static UIFont *Body(void) { UIFont *f = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; return [f fontWithSize:f.pointSize * Scale()]; }
static void Tick(void) { if (Pref(@"haptics") != 1) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred]; }     // 1 = off
static UIFont *Mono(void) { return [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[UIFont monospacedSystemFontOfSize:12.5 * Scale() weight:UIFontWeightRegular]]; }
static NSMutableAttributedString *Plain(NSString *t, UIFont *f, UIColor *c) { return [[NSMutableAttributedString alloc] initWithString:t attributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c}]; }
static NSString *Text(NSDictionary *m) { NSDictionary *f = m[@"fold"]; return f ? [NSString stringWithFormat:@"%@ %@", f[@"title"], f[@"detail"] ?: @""] : m[@"in"] ?: m[@"out"] ?: @""; }

// Terminal colours become real ones; every other terminal code is dropped.
static UIColor *TermColor(int n) {
    static NSArray *c; if (!c) c = @[UIColor.labelColor, RED, GREEN, WARN, BLUE, PURPLE, Dyn(0x00737a, 0x6fd3da), UIColor.secondaryLabelColor];
    if (n < 16) return n == 8 ? UIColor.secondaryLabelColor : c[n % 8];
    int v = n - 16, g = 8 + (n - 232) * 10; if (n >= 232) return Dyn(MIN(g, 140) * 0x10101, MAX(g, 120) * 0x10101);
    int q[] = {0, 95, 135, 175, 215, 255}; return Dyn((q[v / 36] * 3 / 4) << 16 | (q[v / 6 % 6] * 3 / 4) << 8 | q[v % 6] * 3 / 4, MAX(q[v / 36], 90) << 16 | MAX(q[v / 6 % 6], 90) << 8 | MAX(q[v % 6], 90));
}
static NSAttributedString *Term(NSString *t, UIFont *font, UIColor *base) {
    if ([t rangeOfString:@"\x1b["].location == NSNotFound) return Plain(Clean(t), font, base);
    static NSRegularExpression *x; if (!x) x = [NSRegularExpression regularExpressionWithPattern:@"\\x1b\\[([0-9;]*)m" options:0 error:nil];
    NSMutableAttributedString *o = [NSMutableAttributedString new]; __block NSUInteger at = 0; __block UIColor *c = base; __block BOOL bold = NO;
    void (^add)(NSUInteger) = ^(NSUInteger end) { if (end > at) [o appendAttributedString:Plain(Clean([t substringWithRange:NSMakeRange(at, end - at)]), bold ? [UIFont monospacedSystemFontOfSize:font.pointSize weight:UIFontWeightBold] : font, c)]; };
    [x enumerateMatchesInString:t options:0 range:NSMakeRange(0, t.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
        add(m.range.location); at = NSMaxRange(m.range); NSArray<NSString *> *k = [[t substringWithRange:[m rangeAtIndex:1]] componentsSeparatedByString:@";"];
        for (NSUInteger i = 0; i < k.count; i++) {
            int n = k[i].intValue;
            if (n == 0) { c = base; bold = NO; } else if (n == 1) bold = YES; else if (n == 22) bold = NO; else if (n == 2) c = UIColor.secondaryLabelColor; else if (n == 39) c = base;
            else if (n >= 30 && n < 38) c = TermColor(n - 30); else if (n >= 90 && n < 98) c = TermColor(n - 82);
            else if (n == 38 || n == 48) {
                BOOL whole = i + 1 < k.count && k[i + 1].intValue == 2; NSUInteger need = whole ? 4 : 2; if (i + need >= k.count) break;
                if (n == 38) { int v = k[i + 2].intValue & 255, rgb = whole ? v << 16 | (k[i + 3].intValue & 255) << 8 | (k[i + 4].intValue & 255) : 0; c = whole ? Dyn(rgb, rgb) : TermColor(v); }
                i += need;
            }
        }
    }];
    add(t.length); return o;
}
// Added and removed lines, as in a diff.
static NSAttributedString *Diff(NSString *t, UIFont *font) {
    NSMutableAttributedString *o = [NSMutableAttributedString new]; NSArray *l = [Clean(t) componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < l.count; i++) {
        unichar k = [l[i] length] ? [l[i] characterAtIndex:0] : 0; NSMutableAttributedString *x = Plain(i + 1 < l.count ? [l[i] stringByAppendingString:@"\n"] : l[i], font, k == '+' ? GREEN : k == '-' ? RED : UIColor.secondaryLabelColor);
        if (k == '+' || k == '-') [x addAttribute:NSBackgroundColorAttributeName value:[k == '+' ? GREEN : RED colorWithAlphaComponent:.12] range:NSMakeRange(0, x.length)];
        [o appendAttributedString:x];
    }
    return o;
}
// Simple code colours that suit most languages: comments, text, numbers and common words.
static NSAttributedString *Code(NSString *t, NSString *lang, UIFont *font) {
    lang = lang.lowercaseString; if ([lang isEqual:@"diff"] || [lang isEqual:@"patch"]) return Diff(t, font);
    NSMutableAttributedString *o = Plain(t, font, UIColor.labelColor); if (t.length > 60000 || [@[@"md", @"txt", @"log", @"text"] containsObject:lang]) return o;
    BOOL hash = ![@[@"c", @"h", @"m", @"mm", @"cpp", @"cc", @"js", @"mjs", @"cjs", @"ts", @"tsx", @"jsx", @"javascript", @"typescript", @"json", @"css", @"html", @"xml", @"svg", @"go", @"swift", @"java", @"rust", @"rs"] containsObject:lang];
    NSString *words = @"if|else|elif|fi|then|for|while|do|done|in|of|case|esac|switch|default|break|continue|return|function|func|def|class|struct|enum|interface|type|import|from|export|include|package|const|let|var|static|public|private|new|delete|try|except|catch|finally|throw|raise|with|as|async|await|yield|lambda|not|and|or|is|None|True|False|null|nil|true|false|self|this|void|int|char|bool|float|double|long|string|local|end|echo|print|SELECT|FROM|WHERE|INSERT|UPDATE|CREATE|TABLE";
    NSString *pattern = [NSString stringWithFormat:@"(/\\*[\\s\\S]*?\\*/|<!--[\\s\\S]*?-->|(?<![:\\w])//[^\\n]*%@)|(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`)|\\b(\\d[\\w.]*)\\b|\\b(%@)\\b", hash ? @"|(?<![\\w$&{])#[^\\n]*|(?<=\\s)-- [^\\n]*" : @"", words];
    static NSMutableDictionary *made; if (!made) made = [NSMutableDictionary new]; NSRegularExpression *x = made[pattern] ?: (made[pattern] = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil]);
    NSArray *c = @[UIColor.secondaryLabelColor, GREEN, WARN, PURPLE];
    [x enumerateMatchesInString:t options:0 range:NSMakeRange(0, t.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) { for (int g = 1; g < 5; g++) if ([m rangeAtIndex:g].length) [o addAttribute:NSForegroundColorAttributeName value:c[g - 1] range:m.range]; }];
    return o;
}
// Bold, inline code, headings, lists, simple tables and code blocks; enough for an agent's replies.
static NSAttributedString *Markdown(NSString *t) {
    UIFont *body = Body(), *bold = [UIFont systemFontOfSize:body.pointSize weight:UIFontWeightSemibold], *big = [UIFont systemFontOfSize:body.pointSize + 2 weight:UIFontWeightBold], *mono = Mono(), *inl = [UIFont monospacedSystemFontOfSize:body.pointSize - 2 weight:UIFontWeightRegular];
    static NSRegularExpression *x; if (!x) x = [NSRegularExpression regularExpressionWithPattern:@"\\*\\*(.+?)\\*\\*|`([^`]+)`" options:0 error:nil];
    NSMutableAttributedString *o = [NSMutableAttributedString new]; NSMutableArray *code = nil; NSString *lang = @""; NSArray *lines = [t componentsSeparatedByString:@"\n"];
    void (^add)(NSString *, UIFont *, UIColor *) = ^(NSString *s, UIFont *f, UIColor *c) { [o appendAttributedString:Plain(s, f, c)]; };
    void (^rich)(NSString *) = ^(NSString *l) {
        NSUInteger at = 0;
        for (NSTextCheckingResult *m in [x matchesInString:l options:0 range:NSMakeRange(0, l.length)]) {
            add([l substringWithRange:NSMakeRange(at, m.range.location - at)], body, UIColor.labelColor); BOOL b = [m rangeAtIndex:1].length > 0;
            add([[l substringWithRange:[m rangeAtIndex:b ? 1 : 2]] stringByReplacingOccurrencesOfString:@"`" withString:@""], b ? bold : inl, b ? UIColor.labelColor : BLUE); at = NSMaxRange(m.range);
        }
        add([l substringFromIndex:at], body, UIColor.labelColor);
    };
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *l = lines[i], *trim = [l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; BOOL last = i + 1 == lines.count;
        if ([trim hasPrefix:@"```"]) {
            if (!code) { code = [NSMutableArray new]; lang = [trim substringFromIndex:3]; if (!last) continue; }
            [o appendAttributedString:Code([code componentsJoinedByString:@"\n"], lang, mono)]; code = nil; if (!last) add(@"\n", body, UIColor.labelColor); continue;
        }
        if (code) { [code addObject:l]; if (last) [o appendAttributedString:Code([code componentsJoinedByString:@"\n"], lang, mono)]; continue; }     // still being written
        NSRange h = [l rangeOfString:@"^#{1,6} " options:NSRegularExpressionSearch];
        if ([l rangeOfString:@"^\\[[A-Za-z_]+\\] " options:NSRegularExpressionSearch].length) add(l, mono, UIColor.secondaryLabelColor);
        else if (h.length) add([[l substringFromIndex:h.length] stringByReplacingOccurrencesOfString:@"**" withString:@""], big, ACCENT);
        else if ([trim rangeOfString:@"^(-{3,}|\\*{3,}|\\|[-:| ]+\\|)$" options:NSRegularExpressionSearch].length) { if ([trim hasPrefix:@"|"]) continue; add(@"――――――", body, UIColor.tertiaryLabelColor); }
        else if ([trim hasPrefix:@"|"] && [trim hasSuffix:@"|"] && trim.length > 2) {        // a table row: first column bold, the rest after it
            NSMutableArray *cells = [NSMutableArray new]; for (NSString *c in [[trim substringWithRange:NSMakeRange(1, trim.length - 2)] componentsSeparatedByString:@"|"]) [cells addObject:[c stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
            add([[cells[0] stringByReplacingOccurrencesOfString:@"**" withString:@""] stringByReplacingOccurrencesOfString:@"`" withString:@""], bold, ACCENT); [cells removeObjectAtIndex:0]; if (cells.count) { add(@"  ", body, UIColor.labelColor); rich([cells componentsJoinedByString:@" · "]); }
        } else {
            if ([l rangeOfString:@"^\\s*[-*] " options:NSRegularExpressionSearch].length) l = [l stringByReplacingOccurrencesOfString:@"^(\\s*)[-*] " withString:@"$1• " options:NSRegularExpressionSearch range:NSMakeRange(0, l.length)];
            rich(l);
        }
        if (!last) add(@"\n", body, UIColor.labelColor);
    }
    return o;
}

#pragma mark Core connection
@interface Core : NSObject <NSURLSessionDataDelegate>
@property (nonatomic) NSMutableArray<NSMutableDictionary *> *sessions;
@property (nonatomic) NSArray<NSDictionary *> *types;
@property (nonatomic) NSDictionary *settings; @property (nonatomic) NSMutableDictionary *commands;
@property (nonatomic) NSString *status;                     // nil when connected
@end
@implementation Core { NSURLSession *_net; NSMutableData *_rest; }
+ (Core *)it { static Core *c; static dispatch_once_t once; dispatch_once(&once, ^{ c = [Core new]; }); return c; }
- (instancetype)init {
    self = [super init]; _sessions = [NSMutableArray new]; _types = @[]; _status = @"Connecting…";
    NSURLSessionConfiguration *k = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    k.timeoutIntervalForRequest = 60; k.timeoutIntervalForResource = 7 * 86400;      // the core sends a beat every 20 s
    _net = [NSURLSession sessionWithConfiguration:k delegate:self delegateQueue:NSOperationQueue.mainQueue];
    [self listen]; return self;
}
- (NSMutableURLRequest *)request {
    NSString *t = [[NSString stringWithContentsOfFile:[HC_DATA stringByAppendingString:@"/token"] encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kCore]];
    [r setValue:[@"Bearer " stringByAppendingString:t ?: @""] forHTTPHeaderField:@"Authorization"]; return r;
}
- (void)listen { _rest = [NSMutableData new]; [[_net dataTaskWithRequest:[self request]] resume]; }
- (void)tell:(NSString *)sid { [NSNotificationCenter.defaultCenter postNotificationName:kChanged object:sid]; }
- (NSMutableDictionary *)find:(NSString *)sid { for (NSMutableDictionary *s in _sessions) if ([s[@"id"] isEqual:sid]) return s; return nil; }
- (void)post:(NSDictionary *)m done:(void (^)(NSDictionary *reply, NSString *problem))done {
    NSMutableURLRequest *r = [self request]; r.HTTPMethod = @"POST"; r.HTTPBody = [NSJSONSerialization dataWithJSONObject:m options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) {
        NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *p = e ? e.localizedDescription : ((NSHTTPURLResponse *)q).statusCode == 200 ? nil : j[@"error"] ?: @"The core refused this.";
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(j, p); });
    }] resume];
}
// Files of a session's project folder: GET reads or lists, POST adds, DELETE deletes.
- (void)files:(NSString *)method session:(NSString *)sid path:(NSString *)path body:(NSData *)body done:(void (^)(NSData *d, NSString *problem))done { [self files:method where:@{@"s": sid} path:path body:body done:done]; }
- (void)files:(NSString *)method where:(NSDictionary *)where path:(NSString *)path body:(NSData *)body done:(void (^)(NSData *d, NSString *problem))done {
    NSMutableURLRequest *r = [self request]; NSURLComponents *u = [NSURLComponents componentsWithString:[kCore stringByReplacingOccurrencesOfString:@"/io" withString:@"/files"]];
    NSMutableArray *k = [@[[NSURLQueryItem queryItemWithName:@"p" value:path]] mutableCopy]; for (NSString *n in where) [k addObject:[NSURLQueryItem queryItemWithName:n value:where[n]]]; u.queryItems = k; u.percentEncodedQuery = [u.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    r.URL = u.URL; r.HTTPMethod = method; r.HTTPBody = body;
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) {
        BOOL ok = ((NSHTTPURLResponse *)q).statusCode == 200; NSString *p = nil; if (e) p = e.localizedDescription; else if (!ok) p = (d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil][@"error"] : nil) ?: @"The core refused this.";
        dispatch_async(dispatch_get_main_queue(), ^{ done(d, p); });
    }] resume];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h {
    BOOL ok = ((NSHTTPURLResponse *)r).statusCode == 200; h(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d {
    [_rest appendData:d];
    for (;;) {
        NSRange n = [_rest rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, _rest.length)];
        if (n.location == NSNotFound) return;
        NSData *line = [_rest subdataWithRange:NSMakeRange(0, n.location)]; [_rest replaceBytesInRange:NSMakeRange(0, n.location + 1) withBytes:NULL length:0];
        if (line.length) [self receive:[NSJSONSerialization JSONObjectWithData:line options:NSJSONReadingMutableContainers error:nil]];
    }
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
    _status = @"Waiting for the core…"; [self tell:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self listen]; });
}
- (void)receive:(NSDictionary *)m {
    if (m[@"types"]) { _types = m[@"types"]; _sessions = m[@"sessions"]; _settings = m[@"settings"]; _commands = [m[@"commands"] mutableCopy] ?: [NSMutableDictionary new]; _status = nil; [self tell:nil]; for (NSDictionary *s in _sessions) [self tell:s[@"id"]]; return; }
    if (m[@"settings"]) { _settings = m[@"settings"]; return [self tell:nil]; }
    if (m[@"commands"]) return [_commands addEntriesFromDictionary:m[@"commands"]];
    if (m[@"reset"]) { NSMutableDictionary *n = m[@"reset"]; NSUInteger i = [_sessions indexOfObjectPassingTest:^(NSDictionary *x, NSUInteger k, BOOL *stop) { return [x[@"id"] isEqual:n[@"id"]]; }]; if (i != NSNotFound) _sessions[i] = n; [self tell:nil]; return [self tell:n[@"id"]]; }
    if (m[@"add"]) { NSMutableDictionary *s = [m[@"add"] mutableCopy]; s[@"log"] = [NSMutableArray new]; [_sessions addObject:s]; return [self tell:nil]; }
    if (m[@"remove"]) { NSMutableDictionary *s = [self find:m[@"remove"]]; if (s) [_sessions removeObject:s]; [self tell:m[@"remove"]]; return [self tell:nil]; }
    if (m[@"order"]) { NSArray *o = m[@"order"]; [_sessions sortUsingComparator:^(NSDictionary *a, NSDictionary *b) { return [@([o indexOfObject:a[@"id"]]) compare:@([o indexOfObject:b[@"id"]])]; }]; return [self tell:nil]; }
    NSMutableDictionary *s = [self find:m[@"s"]]; if (!s) return;
    if (m[@"name"]) { s[@"name"] = m[@"name"]; [self tell:nil]; }
    else if (m[@"options"]) { s[@"options"] = m[@"options"]; [self tell:nil]; }
    else if (m[@"state"]) { s[@"state"] = m[@"state"]; [self tell:nil]; }
    else {
        NSMutableArray *log = s[@"log"]; NSDictionary *last = log.lastObject; NSString *out = m[@"out"], *fid = m[@"fold"][@"id"];
        NSUInteger at = fid ? [log indexOfObjectWithOptions:NSEnumerationReverse passingTest:^(NSDictionary *x, NSUInteger i, BOOL *stop) { return [x[@"fold"][@"id"] isEqual:fid]; }] : NSNotFound;
        if (at != NSNotFound) log[at] = m;
        else if (out && last[@"out"] && !last[@"choices"] && !m[@"choices"] && [last[@"out"] length] < kJoin) log[log.count - 1] = [@{@"out": [last[@"out"] stringByAppendingString:out]} mutableCopy];
        else [log addObject:m];
    }
    [self tell:s[@"id"]];
}
@end

static void Alert(UIViewController *v, NSString *title, NSString *text) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]; [v presentViewController:a animated:YES completion:nil];
}
static void Problem(UIViewController *v, NSString *text) { Alert(v, @"Not sent", text); }
static void Do(UIViewController *v, NSDictionary *m) { [Core.it post:m done:^(id j, NSString *p) { if (p) Problem(v, p); }]; }
static void AskDelete(UIViewController *v, NSDictionary *s) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete “%@”?", s[@"name"]] message:@"Its history is deleted too." preferredStyle:UIAlertControllerStyleAlert]; NSString *sid = s[@"id"];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { Do(v, @{@"s": sid, @"do": @"remove"}); }]];
    [v presentViewController:a animated:YES completion:nil];
}
static void AskName(UIViewController *v, NSDictionary *s) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Rename session" message:nil preferredStyle:UIAlertControllerStyleAlert]; __weak UIAlertController *w = a; NSString *sid = s[@"id"];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = s[@"name"]; f.clearButtonMode = UITextFieldViewModeAlways; f.autocapitalizationType = UITextAutocapitalizationTypeSentences; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { NSString *n = w.textFields[0].text; if ([n stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) Do(v, @{@"s": sid, @"name": n}); }]];
    [v presentViewController:a animated:YES completion:nil];
}
// The same actions in the list's long-press menu and the session's "more" menu.
static void ShowPage(UIViewController *v, NSString *page, NSString *sid);
static NSString *WholeText(NSDictionary *s) {        // a session as readable text, to share
    NSMutableString *o = [NSMutableString stringWithFormat:@"# %@\n", s[@"name"]]; for (NSDictionary *m in s[@"log"]) { NSDictionary *f = m[@"fold"]; if (f) [o appendFormat:@"\n**%@** `%@`\n", f[@"title"], Clean(f[@"detail"] ?: @"")]; else [o appendFormat:m[@"in"] ? @"\n> %@\n" : @"\n%@\n", [Clean(Text(m)) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]]; } return o;
}
static UIMenu *SessionMenu(UIViewController *v, NSDictionary *s) {
    BOOL closed = [s[@"state"] isEqual:@"closed"]; NSString *sid = s[@"id"]; __weak UIViewController *w = v;
    UIAction *(^item)(NSString *, NSString *, void (^)(UIViewController *)) = ^(NSString *t, NSString *i, void (^f)(UIViewController *)) { return [UIAction actionWithTitle:t image:[UIImage systemImageNamed:i] identifier:nil handler:^(UIAction *a) { if (w) f(w); }]; };
    UIAction *del = item(@"Delete", @"trash", ^(UIViewController *x) { AskDelete(x, s); }); del.attributes = UIMenuElementAttributesDestructive;
    return [UIMenu menuWithTitle:[s[@"folder"] stringByReplacingOccurrencesOfString:@"/var/jb/var/mobile" withString:@"~"] ?: @"" children:@[[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[item(@"All changes", @"plus.forwardslash.minus", ^(UIViewController *x) { ShowPage(x, @"changes", sid); }), item(@"Usage", @"chart.bar", ^(UIViewController *x) { ShowPage(x, @"usage", sid); }), item(@"Connectors", @"link", ^(UIViewController *x) { ShowPage(x, @"connectors", sid); }),
            item(@"Copy into new session", @"arrow.triangle.branch", ^(UIViewController *x) { [Core.it post:@{@"s": sid, @"back": @{@"fork": @YES}} done:^(NSDictionary *j, NSString *p) { if (p) return Problem(x, p); ShowPage(x, @"open", j[@"id"]); }]; }), item(@"Share conversation", @"square.and.arrow.up", ^(UIViewController *x) { ShowPage(x, @"share", sid); })]],
        item(@"Rename", @"pencil", ^(UIViewController *x) { AskName(x, s); }),
        closed ? item(@"Reopen", @"play", ^(UIViewController *x) { Do(x, @{@"s": sid, @"do": @"open"}); }) : item(@"Close session", @"xmark", ^(UIViewController *x) { Do(x, @{@"s": sid, @"do": @"close"}); }), del]];
}

#pragma mark Project files
static NSString *Bytes(double n) { return [NSByteCountFormatter stringFromByteCount:n countStyle:NSByteCountFormatterCountStyleFile]; }
@interface Viewer : UIViewController <UITextViewDelegate>
@property (nonatomic) NSDictionary *where; @property (nonatomic) NSString *path, *fresh, *ghost;       // fresh: text to start with when the file does not exist yet
@end
@implementation Viewer { UITextView *_edit; NSString *_saved; UILabel *_example; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.view.backgroundColor = BG; if (!self.title) self.title = self.path.lastPathComponent; self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    __weak Viewer *me = self; [Core.it files:@"GET" where:self.where path:self.path body:nil done:^(NSData *d, NSString *p) { if (p && me.fresh && [p containsString:@"no longer"]) [me show:[me.fresh dataUsingEncoding:NSUTF8StringEncoding] problem:nil new:YES]; else [me show:d problem:p new:NO]; }];
}
- (void)show:(NSData *)d problem:(NSString *)p new:(BOOL)new {
    UIImage *i = p ? nil : [UIImage imageWithData:d]; UIView *v;
    if (i) { UIImageView *w = [[UIImageView alloc] initWithImage:i]; w.contentMode = UIViewContentModeScaleAspectFit; v = w; }
    else {
        BOOL cut = d.length > 300000; NSData *part = cut ? [d subdataWithRange:NSMakeRange(0, 300000)] : d; NSString *t = p ? nil : [[NSString alloc] initWithData:part encoding:NSUTF8StringEncoding]; if (!p && !t && cut) t = [[NSString alloc] initWithData:part encoding:NSISOLatin1StringEncoding];
        if ([part rangeOfData:[NSData dataWithBytes:"\0" length:1] options:0 range:NSMakeRange(0, MIN(part.length, 4000))].length) t = nil;
        UITextView *w = [UITextView new]; w.editable = NO; w.backgroundColor = UIColor.clearColor; w.textContainerInset = UIEdgeInsetsMake(12, 10, 30, 10); w.alwaysBounceVertical = YES; w.autocorrectionType = UITextAutocorrectionTypeNo; w.autocapitalizationType = UITextAutocapitalizationTypeNone; w.smartQuotesType = UITextSmartQuotesTypeNo; w.smartDashesType = UITextSmartDashesTypeNo; w.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
        w.attributedText = t.length ? Code(cut ? [t stringByAppendingString:@"\n… (only the first part is shown)"] : t, self.path.pathExtension, Mono()) : Plain(p ?: t ? (p ?: self.ghost ?: @"This file is empty.") : [NSString stringWithFormat:@"This kind of file cannot be shown (%@).", Bytes(d.length)], [UIFont preferredFontForTextStyle:UIFontTextStyleBody], UIColor.secondaryLabelColor); v = w;
        if (t && !cut) { _edit = w; _saved = t; self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:self action:@selector(edit)]; }
    }
    v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; UIView *b = self.view;
    [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:b.topAnchor], [v.leadingAnchor constraintEqualToAnchor:b.leadingAnchor], [v.trailingAnchor constraintEqualToAnchor:b.trailingAnchor], [v.bottomAnchor constraintEqualToAnchor:b.keyboardLayoutGuide.topAnchor]]]; if (new) [self edit];
}
- (void)edit {
    _edit.editable = YES; _edit.attributedText = Plain(_saved, Mono(), UIColor.labelColor); _edit.typingAttributes = @{NSFontAttributeName: Mono(), NSForegroundColorAttributeName: UIColor.labelColor}; if (!self.ghost || _saved.length) [_edit becomeFirstResponder]; self.modalInPresentation = YES; self.navigationController.modalInPresentation = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)]; if (!self.ghost || _example) return;
    UILabel *l = _example = [UILabel new]; l.text = self.ghost; l.numberOfLines = 0; l.font = Body(); l.textColor = UIColor.placeholderTextColor; l.hidden = _saved.length > 0; l.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:l]; _edit.delegate = self;
    [NSLayoutConstraint activateConstraints:@[[l.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12], [l.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16], [l.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16]]];
}
- (void)textViewDidChange:(UITextView *)t { _example.hidden = t.text.length > 0; }
- (void)save {
    NSString *t = _edit.text; __weak Viewer *me = self; [Core.it files:@"PUT" where:self.where path:self.path body:[t dataUsingEncoding:NSUTF8StringEncoding] done:^(NSData *d, NSString *p) { Viewer *v = me; if (!v) return; if (p) return Alert(v, @"Not saved", p); v->_saved = t; v->_example.hidden = t.length > 0; v->_edit.editable = NO; v->_edit.attributedText = Code(t, v.path.pathExtension, Mono()); v.navigationController.modalInPresentation = v.modalInPresentation = NO;
        v.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:v action:@selector(edit)]; }];
}
@end
@interface Files : UITableViewController
@property (nonatomic) NSDictionary *where; @property (nonatomic) NSString *path;             // path inside the project folder; empty for the folder itself
@end
@implementation Files { NSArray<NSDictionary *> *_files; UIBarButtonItem *_del; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.view.backgroundColor = BG; self.title = self.path.length ? self.path.lastPathComponent : @"Project files"; self.tableView.allowsMultipleSelectionDuringEditing = YES; self.tableView.tableFooterView = [UIView new];
    self.navigationItem.rightBarButtonItem = self.editButtonItem; _del = [[UIBarButtonItem alloc] initWithTitle:@"Delete" style:UIBarButtonItemStylePlain target:self action:@selector(deleteChosen)]; _del.tintColor = UIColor.systemRedColor;
    self.toolbarItems = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], _del];
    self.refreshControl = [UIRefreshControl new]; [self.refreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self load]; }
- (void)load {
    __weak Files *me = self; [Core.it files:@"GET" where:self.where path:self.path body:nil done:^(NSData *d, NSString *p) {
        Files *f = me; if (!f) return; [f.refreshControl endRefreshing]; NSArray *all = p ? @[] : [NSJSONSerialization JSONObjectWithData:d options:0 error:nil][@"files"] ?: @[];
        f->_files = [all sortedArrayUsingComparator:^(NSDictionary *a, NSDictionary *b) { return [a[@"dir"] boolValue] != [b[@"dir"] boolValue] ? ([a[@"dir"] boolValue] ? NSOrderedAscending : NSOrderedDescending) : [a[@"name"] localizedStandardCompare:b[@"name"]]; }];
        UILabel *l = [UILabel new]; l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.secondaryLabelColor; l.text = p ?: @"This folder is empty."; f.tableView.backgroundView = f->_files.count ? nil : l;
        [f.tableView reloadData]; [f mark];
    }];
}
- (NSString *)full:(NSIndexPath *)i { return [self.path stringByAppendingPathComponent:_files[i.row][@"name"]]; }
- (void)mark { NSUInteger n = self.tableView.indexPathsForSelectedRows.count; _del.enabled = n > 0; _del.title = n ? [NSString stringWithFormat:@"Delete %lu", (unsigned long)n] : @"Delete"; }
- (void)setEditing:(BOOL)e animated:(BOOL)a { [super setEditing:e animated:a]; [self.navigationController setToolbarHidden:!e animated:a]; [self mark]; }
- (void)deleteChosen { [self remove:self.tableView.indexPathsForSelectedRows from:_del]; }
- (void)remove:(NSArray<NSIndexPath *> *)rows from:(id)x {
    if (!rows.count) return; NSMutableArray *paths = [NSMutableArray new]; BOOL dir = NO; for (NSIndexPath *i in rows) { [paths addObject:[self full:i]]; dir |= [_files[i.row][@"dir"] boolValue]; }
    NSString *what = paths.count == 1 ? [NSString stringWithFormat:@"“%@”", [paths[0] lastPathComponent]] : [NSString stringWithFormat:@"%lu items", (unsigned long)paths.count]; __weak Files *me = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete %@?", what] message:dir ? @"Folders are deleted with everything in them. This cannot be undone." : @"This cannot be undone." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *k) { [me erase:paths]; }]]; [self presentViewController:a animated:YES completion:nil];
}
- (void)erase:(NSArray *)paths {
    dispatch_group_t g = dispatch_group_create(); __block NSString *bad = nil; __weak Files *me = self;
    for (NSString *p in paths) { dispatch_group_enter(g); [Core.it files:@"DELETE" where:self.where path:p body:nil done:^(NSData *d, NSString *e) { if (e) bad = [NSString stringWithFormat:@"%@: %@", p.lastPathComponent, e]; dispatch_group_leave(g); }]; }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ [me setEditing:NO animated:YES]; [me load]; if (bad && me) Alert(me, @"Not deleted", bad); });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _files.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"f"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"f"]; NSDictionary *f = _files[i.row]; BOOL dir = [f[@"dir"] boolValue]; NSString *e = [f[@"name"] pathExtension].lowercaseString;
    c.backgroundColor = UIColor.clearColor; c.textLabel.text = f[@"name"]; c.textLabel.textColor = [f[@"name"] hasPrefix:@"."] ? UIColor.secondaryLabelColor : UIColor.labelColor; c.accessoryType = dir ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    NSString *when = [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:[f[@"time"] doubleValue] / 1000] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    c.detailTextLabel.text = dir ? when : [NSString stringWithFormat:@"%@ · %@", Bytes([f[@"size"] doubleValue]), when]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = [UIImage systemImageNamed:dir ? @"folder.fill" : [@[@"png", @"jpg", @"jpeg", @"gif", @"heic", @"webp"] containsObject:e] ? @"photo" : @"doc.text"]; c.imageView.tintColor = dir ? ACCENT : UIColor.secondaryLabelColor; return c;
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)i {
    __weak Files *me = self; UIContextualAction *d = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { done(NO); [me remove:@[i] from:v]; }]; d.image = [UIImage systemImageNamed:@"trash"];
    return [UISwipeActionsConfiguration configurationWithActions:@[d]];
}
- (void)tableView:(UITableView *)t didDeselectRowAtIndexPath:(NSIndexPath *)i { [self mark]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
    if (self.isEditing) return [self mark];
    if ([_files[i.row][@"dir"] boolValue]) { Files *f = [Files new]; f.where = self.where; f.path = [self full:i]; [self.navigationController pushViewController:f animated:YES]; }
    else { Viewer *f = [Viewer new]; f.where = self.where; f.path = [self full:i]; [self.navigationController pushViewController:f animated:YES]; }
}
@end

#pragma mark One entry of a session
static NSCache<NSString *, UIImage *> *Pictures(void) { static NSCache *c; if (!c) c = [NSCache new]; return c; }
@interface Entry : UITableViewCell <UITextViewDelegate>
@property (nonatomic) BOOL tools; @property (nonatomic, copy) void (^share)(NSString *); @property (nonatomic) NSString *sid; @property (nonatomic) UITextView *text; @property (nonatomic) UIView *box, *bar; @property (nonatomic) UIStackView *stack; @property (nonatomic, copy) void (^pick)(NSString *); @property (nonatomic, copy) void (^toggle)(void); @property (nonatomic, copy) void (^look)(NSString *);
@end
@implementation Entry { UILabel *_head, *_more; UITapGestureRecognizer *_tap; BOOL _open; NSUInteger _use; }
- (instancetype)initWithStyle:(UITableViewCellStyle)st reuseIdentifier:(NSString *)r {
    self = [super initWithStyle:st reuseIdentifier:r]; self.backgroundColor = UIColor.clearColor; self.selectionStyle = UITableViewCellSelectionStyleNone;
    _box = [UIView new]; _box.layer.cornerRadius = 10; _bar = [UIView new]; _bar.backgroundColor = WARN;
    _text = [UITextView new]; _text.scrollEnabled = NO; _text.editable = NO; _text.backgroundColor = UIColor.clearColor; _text.textContainerInset = UIEdgeInsetsZero; _text.textContainer.lineFragmentPadding = 0; _text.textColor = UIColor.labelColor; _text.adjustsFontForContentSizeCategory = YES; _text.dataDetectorTypes = UIDataDetectorTypeLink; _text.delegate = self;
    _head = [UILabel new]; _more = [UILabel new]; _more.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]; _more.textColor = ACCENT;
    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]; [_box addGestureRecognizer:_tap];
    _stack = [[UIStackView alloc] initWithArrangedSubviews:@[_head, _text, _more]]; _stack.axis = UILayoutConstraintAxisVertical; _stack.spacing = 8;
    for (UIView *v in @[_box, _bar, _stack]) v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:_box]; [_box addSubview:_bar]; [_box addSubview:_stack]; UIView *c = self.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [_box.topAnchor constraintEqualToAnchor:c.topAnchor constant:4], [_box.bottomAnchor constraintEqualToAnchor:c.bottomAnchor constant:-4],
        [_box.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:10], [_box.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-10],
        [_bar.leadingAnchor constraintEqualToAnchor:_box.leadingAnchor], [_bar.widthAnchor constraintEqualToConstant:3], [_bar.topAnchor constraintEqualToAnchor:_box.topAnchor], [_bar.bottomAnchor constraintEqualToAnchor:_box.bottomAnchor],
        [_stack.topAnchor constraintEqualToAnchor:_box.topAnchor constant:8], [_stack.bottomAnchor constraintEqualToAnchor:_box.bottomAnchor constant:-8],
        [_stack.leadingAnchor constraintEqualToAnchor:_box.leadingAnchor constant:12], [_stack.trailingAnchor constraintEqualToAnchor:_box.trailingAnchor constant:-12]]];
    return self;
}
// Links open inside the app. Safari's own view is used: it works here, WKWebView does not.
- (BOOL)textView:(UITextView *)t shouldInteractWithURL:(NSURL *)u inRange:(NSRange)r interaction:(UITextItemInteraction)i {
    if (i != UITextItemInteractionInvokeDefaultAction || ![@[@"http", @"https"] containsObject:u.scheme.lowercaseString ?: @""]) return YES;
    UIViewController *v = self.window.rootViewController; while (v.presentedViewController) v = v.presentedViewController;
    [v presentViewController:[[SFSafariViewController alloc] initWithURL:u] animated:YES completion:nil]; return NO;
}
- (void)tapped:(UITapGestureRecognizer *)g { if (_open && CGRectContainsPoint(_text.bounds, [g locationInView:_text])) return; if (self.toggle) self.toggle(); }     // an open block's text can be selected
// Tool use: a coloured dot, the name and what it does; below it a few lines of the result, or all of it.
- (void)fold:(NSDictionary *)f open:(BOOL)open {
    NSString *st = f[@"state"], *all = f[@"text"] ?: @"", *note = f[@"note"]; BOOL diff = [f[@"kind"] isEqual:@"diff"], list = [f[@"kind"] isEqual:@"list"]; UIFont *font = Mono();
    NSMutableAttributedString *h = Plain(@"● ", font, [st isEqual:@"busy"] ? WARN : [st isEqual:@"ok"] ? GREEN : [st isEqual:@"failed"] ? RED : UIColor.tertiaryLabelColor);
    [h appendAttributedString:Plain(f[@"title"], [UIFont monospacedSystemFontOfSize:font.pointSize weight:UIFontWeightBold], UIColor.labelColor)];
    if ([f[@"detail"] length]) [h appendAttributedString:Plain([NSString stringWithFormat:@"  %@", Clean(f[@"detail"])], font, BLUE)];
    _head.attributedText = h; _head.numberOfLines = open ? 0 : 2; _head.lineBreakMode = NSLineBreakByTruncatingTail;
    NSArray *lines = [all componentsSeparatedByString:@"\n"]; NSUInteger few = list ? 30 : diff ? 8 : 4; NSString *t = all;
    if (!open) {
        if (note) t = note; else { NSMutableArray *k = [NSMutableArray new]; for (NSString *l in [lines subarrayWithRange:NSMakeRange(0, MIN(few, lines.count))]) [k addObject:l.length > 160 ? [[l substringToIndex:160] stringByAppendingString:@"…"] : l]; t = [k componentsJoinedByString:@"\n"]; }
    } else if (!all.length) t = note ?: @"";
    BOOL isNote = t == note; _text.attributedText = isNote ? Plain(t, font, UIColor.secondaryLabelColor) : diff ? Diff(t, font) : Term(t, font, [st isEqual:@"failed"] ? RED : UIColor.secondaryLabelColor);
    _text.hidden = !t.length; NSUInteger left = lines.count > few ? lines.count - few : 0;
    _more.text = open ? @"Show less" : note ? @"Show" : left ? [NSString stringWithFormat:@"Show %lu more lines", (unsigned long)left] : @"Show all"; _more.hidden = !open && !left && !(note && all.length) && [f[@"detail"] length] < 90 && [t isEqual:all];
}
- (void)show:(NSDictionary *)m active:(BOOL)active markdown:(BOOL)md open:(BOOL)open {
    BOOL mine = m[@"in"] != nil; NSArray *choices = m[@"choices"]; NSDictionary *f = m[@"fold"]; NSUInteger use = ++_use;
    _box.backgroundColor = mine ? MINE : UIColor.clearColor; _bar.hidden = !choices; _head.hidden = _more.hidden = !f; _tap.enabled = f != nil; _open = open; _stack.spacing = f ? 4 : 8; _text.selectable = !mine && (!f || open);
    for (UIView *v in _stack.arrangedSubviews.copy) if (v != _text && v != _head && v != _more) [v removeFromSuperview];
    if (f) return [self fold:f open:open];
    NSString *t = [(m[@"in"] ?: m[@"out"]) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    _text.attributedText = mine || choices ? Plain(Clean(t), Body(), UIColor.labelColor) : md ? Markdown(Clean(t)) : Term(t, Mono(), UIColor.labelColor);
    _text.hidden = !t.length; NSArray *files = m[@"files"];
    if (self.tools && !mine && !choices && t.length) {
        UIStackView *row = [UIStackView new]; row.spacing = 4; __weak Entry *me = self; __block __weak UIButton *copy;
        UIButton *(^icon)(NSString *, NSString *, void (^)(void)) = ^(NSString *i, NSString *label, void (^f)(void)) { UIButtonConfiguration *k = UIButtonConfiguration.plainButtonConfiguration; k.image = [UIImage systemImageNamed:i withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14]]; k.baseForegroundColor = UIColor.secondaryLabelColor; k.contentInsets = NSDirectionalEdgeInsetsMake(6, 0, 6, 14); UIButton *b = [UIButton buttonWithConfiguration:k primaryAction:[UIAction actionWithHandler:^(UIAction *a) { Tick(); f(); }]]; b.accessibilityLabel = label; return b; };
        UIButton *c = icon(@"doc.on.doc", @"Copy", ^{ UIPasteboard.generalPasteboard.string = Clean(t); UIButtonConfiguration *k = copy.configuration; k.image = [UIImage systemImageNamed:@"checkmark"]; copy.configuration = k; }); copy = c;
        [row addArrangedSubview:c]; [row addArrangedSubview:icon(@"square.and.arrow.up", @"Share", ^{ if (me.share) me.share(Clean(t)); })]; [row addArrangedSubview:[UIView new]]; [_stack addArrangedSubview:row];
    }
    if (files.count) {
        UIStackView *row = [UIStackView new]; row.spacing = 8;
        for (NSString *p in files) {
            if (![@[@"jpg", @"jpeg", @"png", @"gif", @"webp"] containsObject:p.pathExtension.lowercaseString]) {
                UIButtonConfiguration *k = UIButtonConfiguration.grayButtonConfiguration; k.image = [UIImage systemImageNamed:@"doc"]; k.imagePadding = 6; k.title = p.lastPathComponent; k.titleLineBreakMode = NSLineBreakByTruncatingMiddle; k.buttonSize = UIButtonConfigurationSizeSmall; __weak Entry *q = self;
                [row addArrangedSubview:[UIButton buttonWithConfiguration:k primaryAction:[UIAction actionWithHandler:^(UIAction *a) { if (q.look) q.look(p); }]]]; continue;
            }
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.imageView.contentMode = UIViewContentModeScaleAspectFill; b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill; b.contentVerticalAlignment = UIControlContentVerticalAlignmentFill; b.layer.cornerRadius = 8; b.clipsToBounds = YES; b.backgroundColor = UIColor.quaternarySystemFillColor; b.accessibilityLabel = p.lastPathComponent;
            CGFloat w = MIN(110, 300. / files.count - 8); [b.widthAnchor constraintEqualToConstant:w].active = YES; [b.heightAnchor constraintEqualToConstant:w].active = YES; __weak Entry *me = self; __weak UIButton *wb = b;
            [b addAction:[UIAction actionWithHandler:^(UIAction *a) { if (me.look) me.look(p); }] forControlEvents:UIControlEventTouchUpInside]; [row addArrangedSubview:b];
            NSString *key = [self.sid stringByAppendingPathComponent:p]; UIImage *i = [Pictures() objectForKey:key]; if (i) { [b setImage:i forState:UIControlStateNormal]; continue; }
            [Core.it files:@"GET" session:self.sid path:p body:nil done:^(NSData *d, NSString *e) {
                UIImage *full = e ? nil : [UIImage imageWithData:d]; CGFloat k = 330 / MAX(1, MIN(full.size.width, full.size.height)); UIImage *small = [full imageByPreparingThumbnailOfSize:CGSizeMake(full.size.width * k, full.size.height * k)];
                if (small) [Pictures() setObject:small forKey:key]; Entry *s = me; if (s && s->_use == use) [wb setImage:small ?: [UIImage systemImageNamed:@"photo"] forState:UIControlStateNormal];
            }];
        }
        [row addArrangedSubview:[UIView new]]; [_stack addArrangedSubview:row];
    }
    for (NSString *c in choices) {
        UIButtonConfiguration *k = UIButtonConfiguration.tintedButtonConfiguration; k.title = c; k.buttonSize = UIButtonConfigurationSizeLarge; __weak Entry *me = self;
        UIButton *b = [UIButton buttonWithConfiguration:k primaryAction:[UIAction actionWithHandler:^(UIAction *a) { Tick(); if (me.pick) me.pick(c); }]]; b.enabled = active; [_stack addArrangedSubview:b];
    }
}
@end

#pragma mark Pages
@interface Row : NSObject
@property (nonatomic) NSString *title, *value, *icon, *sub; @property (nonatomic, copy) void (^del)(void); @property (nonatomic) BOOL isSwitch, on, red, check; @property (nonatomic, copy) void (^act)(BOOL on);
@end
@implementation Row
@end
static Row *R(NSString *t, NSString *v, NSString *icon, void (^act)(BOOL)) { Row *r = [Row new]; r.title = t; r.value = v; r.icon = icon; r.act = act; return r; }
static Row *S(NSString *t, NSString *icon, BOOL on, void (^act)(BOOL)) { Row *r = R(t, nil, icon, act); r.isSwitch = YES; r.on = on; return r; }
// A page of rows; "build" is asked again after every change.
@interface Page : UITableViewController
@property (nonatomic, copy) void (^appear)(void);
@property (nonatomic, copy) NSArray *(^build)(Page *);      // sections: @[title, footer, rows]
@end
@implementation Page { NSArray *_parts; }
- (void)viewDidLoad { [super viewDidLoad]; self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:kChanged object:nil]; [self again]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; if (self.appear) self.appear(); }
- (void)changed:(NSNotification *)n { if (!n.object) [self again]; }
- (void)again { _parts = self.build(self); [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _parts.count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return _parts[s][0]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return _parts[s][1]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_parts[s][2] count]; }
- (Row *)row:(NSIndexPath *)i { return _parts[i.section][2][i.row]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    Row *r = [self row:i]; NSString *kind = r.sub ? @"b" : @"r"; UITableViewCell *c = [t dequeueReusableCellWithIdentifier:kind] ?: [[UITableViewCell alloc] initWithStyle:r.sub ? UITableViewCellStyleSubtitle : UITableViewCellStyleValue1 reuseIdentifier:kind];
    c.textLabel.text = r.title; c.textLabel.textColor = r.red ? UIColor.systemRedColor : UIColor.labelColor; c.detailTextLabel.text = r.sub ?: r.value; c.detailTextLabel.numberOfLines = r.sub ? 3 : 1; c.detailTextLabel.textColor = UIColor.secondaryLabelColor; c.imageView.image = r.icon ? [UIImage systemImageNamed:r.icon] : nil; c.imageView.tintColor = r.red ? UIColor.systemRedColor : ACCENT; c.accessoryView = nil;
    c.accessoryType = r.check ? UITableViewCellAccessoryCheckmark : r.value && r.act ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone; c.selectionStyle = r.act && !r.isSwitch ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    if (r.isSwitch) { UISwitch *w = [UISwitch new]; w.on = r.on; w.onTintColor = ACCENT; w.accessibilityLabel = r.title; __weak UISwitch *ww = w; [w addAction:[UIAction actionWithHandler:^(UIAction *a) { Tick(); r.act(ww.on); }] forControlEvents:UIControlEventValueChanged]; c.accessoryView = w; }
    return c;
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)i {
    Row *r = [self row:i]; if (!r.del) return nil; __weak Page *me = self;
    UIContextualAction *d = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) {
        done(NO); UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete “%@”?", r.title] message:@"This cannot be undone." preferredStyle:UIAlertControllerStyleAlert]; [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]]; [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *k) { r.del(); }]]; [me presentViewController:a animated:YES completion:nil]; }];
    return [UISwipeActionsConfiguration configurationWithActions:@[d]];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { [t deselectRowAtIndexPath:i animated:YES]; Row *r = [self row:i]; if (r.act && !r.isSwitch) { Tick(); r.act(YES); } }
@end
static Page *NewPage(NSString *title, NSArray *(^build)(Page *)) { Page *p = [[Page alloc] initWithStyle:UITableViewStyleInsetGrouped]; p.title = title; p.build = build; return p; }
#include "pages.m"

#pragma mark Session
@interface Chat : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic) NSString *sid; @property (nonatomic) UITableView *table; @property (nonatomic) UITextView *input; @property (nonatomic) UILabel *hint, *state; @property (nonatomic) NSInteger focus;      // focus: entry to show first, from search; 0 is none, 1 the first
@end
@interface Item : NSObject              // something waiting to be sent
@property (nonatomic) UIImage *image; @property (nonatomic) NSData *data; @property (nonatomic) NSString *name;
@end
@implementation Item
@end
@interface Hints : UITableView <UITableViewDataSource, UITableViewDelegate>        // the list above the input for / and @
@property (nonatomic) NSArray<NSArray *> *rows; @property (nonatomic, copy) void (^pick)(NSString *);
@end
@implementation Hints
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"h"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"h"]; c.backgroundColor = UIColor.clearColor; c.textLabel.text = self.rows[i.row][0]; c.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium]; c.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle; c.detailTextLabel.text = self.rows[i.row][1]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { Tick(); self.pick(self.rows[i.row][0]); }
@end
static NSMutableDictionary<NSString *, NSString *> *Drafts(void) { static NSMutableDictionary *d; if (!d) d = [NSMutableDictionary new]; return d; }     // unsent text per session
// How much of each session has been looked at; more than that is new.
static NSMutableDictionary<NSString *, NSNumber *> *Seen(void) { static NSMutableDictionary *d; if (!d) d = [NSMutableDictionary new]; return d; }
static NSNumber *LogSize(NSDictionary *s) { NSUInteger n = 0; for (NSDictionary *m in s[@"log"]) n += [Text(m) length] + [m[@"fold"][@"text"] length]; return @(n); }
@implementation Chat { NSLayoutConstraint *_height; BOOL _due; NSUInteger _shown; UIButton *_send, *_down, *_plus; NSMutableSet *_open; NSMutableArray<Item *> *_pictures; UIStackView *_strip, *_chips; UIScrollView *_chipBox; NSLayoutConstraint *_stripHeight, *_chipHeight, *_hintHeight; BOOL _sending; NSString *_chipsNow, *_before; Hints *_hints; NSUInteger _asked; Dictation *_ear; UIButton *_mic; }
- (NSDictionary *)session { return [Core.it find:self.sid]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.view.backgroundColor = BG; self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    _table = [UITableView new]; _table.dataSource = self; _table.delegate = self; _table.separatorStyle = UITableViewCellSeparatorStyleNone; _table.backgroundColor = UIColor.clearColor; _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; [_table registerClass:Entry.class forCellReuseIdentifier:@"e"];
    _input = [UITextView new]; _input.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; _input.delegate = self; _input.layer.cornerRadius = 18; _input.layer.borderWidth = 1; _input.layer.borderColor = UIColor.separatorColor.CGColor; _input.textContainerInset = UIEdgeInsetsMake(8, 10, 8, 10); _input.backgroundColor = UIColor.clearColor; _input.accessibilityLabel = @"Input";
    _input.autocorrectionType = UITextAutocorrectionTypeNo; _input.autocapitalizationType = UITextAutocapitalizationTypeNone; _input.smartQuotesType = UITextSmartQuotesTypeNo; _input.smartDashesType = UITextSmartDashesTypeNo;   // commands must arrive as typed
    _hint = [UILabel new]; _hint.text = @"Type here"; _hint.textColor = UIColor.placeholderTextColor; _hint.font = _input.font;
    UIButtonConfiguration *k = UIButtonConfiguration.filledButtonConfiguration; k.image = [UIImage systemImageNamed:@"arrow.up"]; k.cornerStyle = UIButtonConfigurationCornerStyleCapsule; k.baseForegroundColor = Dyn(0xffffff, 0x0e1a14);
    __weak Chat *me = self; _send = [UIButton buttonWithConfiguration:k primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [me send]; }]]; _send.accessibilityLabel = @"Send";
    UIButtonConfiguration *q = UIButtonConfiguration.grayButtonConfiguration; q.image = [UIImage systemImageNamed:@"chevron.down"]; q.cornerStyle = UIButtonConfigurationCornerStyleCapsule; q.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
    _down = [UIButton buttonWithConfiguration:q primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [me bottom]; }]]; _down.accessibilityLabel = @"Jump to latest"; _down.alpha = 0;
    _open = [NSMutableSet new]; _pictures = [NSMutableArray new]; _strip = [UIStackView new]; _strip.spacing = 8; _strip.clipsToBounds = YES; _stripHeight = [_strip.heightAnchor constraintEqualToConstant:0];
    UIButtonConfiguration *pk = UIButtonConfiguration.grayButtonConfiguration; pk.image = [UIImage systemImageNamed:@"plus"]; pk.cornerStyle = UIButtonConfigurationCornerStyleCapsule; pk.contentInsets = NSDirectionalEdgeInsetsZero;
    _plus = [UIButton buttonWithConfiguration:pk primaryAction:nil]; _plus.accessibilityLabel = @"Add a photo"; _plus.showsMenuAsPrimaryAction = YES;
    _plus.menu = [UIMenu menuWithChildren:@[[UIAction actionWithTitle:@"Take photo" image:[UIImage systemImageNamed:@"camera"] identifier:nil handler:^(UIAction *a) { [me camera]; }], [UIAction actionWithTitle:@"Choose photos" image:[UIImage systemImageNamed:@"photo.on.rectangle"] identifier:nil handler:^(UIAction *a) { [me choose]; }]]];
    _plus.menu = [UIMenu menuWithChildren:[_plus.menu.children arrayByAddingObjectsFromArray:@[[UIAction actionWithTitle:@"Choose files" image:[UIImage systemImageNamed:@"doc"] identifier:nil handler:^(UIAction *a) { [me chooseFiles]; }],
        [UIAction actionWithTitle:@"Mention a project file" image:[UIImage systemImageNamed:@"at"] identifier:nil handler:^(UIAction *a) { [me type:@"@"]; }], [UIAction actionWithTitle:@"Commands" image:[UIImage systemImageNamed:@"command"] identifier:nil handler:^(UIAction *a) { [me type:@"/"]; }]]]]; _plus.accessibilityLabel = @"Add";
    _chips = [UIStackView new]; _chips.spacing = 6; _chipBox = [UIScrollView new]; _chipBox.showsHorizontalScrollIndicator = NO; _chips.translatesAutoresizingMaskIntoConstraints = NO; [_chipBox addSubview:_chips]; _chipHeight = [_chipBox.heightAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[[_chips.leadingAnchor constraintEqualToAnchor:_chipBox.contentLayoutGuide.leadingAnchor constant:12], [_chips.trailingAnchor constraintEqualToAnchor:_chipBox.contentLayoutGuide.trailingAnchor constant:-12], [_chips.topAnchor constraintEqualToAnchor:_chipBox.contentLayoutGuide.topAnchor], [_chips.bottomAnchor constraintEqualToAnchor:_chipBox.contentLayoutGuide.bottomAnchor], [_chips.heightAnchor constraintEqualToAnchor:_chipBox.frameLayoutGuide.heightAnchor]]];
    _hints = [Hints new]; _hints.dataSource = _hints; _hints.delegate = _hints; _hints.rowHeight = 48; _hints.layer.cornerRadius = 12; _hints.layer.borderWidth = 1; _hints.layer.borderColor = UIColor.separatorColor.CGColor; _hints.backgroundColor = UIColor.secondarySystemBackgroundColor; _hints.hidden = YES; _hintHeight = [_hints.heightAnchor constraintEqualToConstant:0]; _hints.pick = ^(NSString *t) { [me complete:t]; };
    UIButtonConfiguration *mk = UIButtonConfiguration.plainButtonConfiguration; mk.image = [UIImage systemImageNamed:@"mic"]; mk.contentInsets = NSDirectionalEdgeInsetsZero; mk.baseForegroundColor = UIColor.secondaryLabelColor; _mic = [UIButton buttonWithConfiguration:mk primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [me dictate]; }]]; _mic.accessibilityLabel = @"Dictate"; _input.textContainerInset = UIEdgeInsetsMake(8, 10, 8, 36);
    _ear = [Dictation new]; _ear.heard = ^(NSString *t) { [me heard:t]; }; _ear.ended = ^(NSString *p) { [me micLook]; if (p && me) Alert(me, @"Dictation", p); };
    for (UIView *v in @[_table, _chipBox, _strip, _plus, _input, _hint, _mic, _send, _down, _hints]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UIView *v = self.view; UILayoutGuide *g = v.safeAreaLayoutGuide; _height = [_input.heightAnchor constraintEqualToConstant:38];
    [NSLayoutConstraint activateConstraints:@[_height,
        [_table.topAnchor constraintEqualToAnchor:v.topAnchor], [_table.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [_table.trailingAnchor constraintEqualToAnchor:v.trailingAnchor], [_table.bottomAnchor constraintEqualToAnchor:_chipBox.topAnchor constant:-6], [_chipBox.bottomAnchor constraintEqualToAnchor:_strip.topAnchor constant:-4], [_chipBox.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [_chipBox.trailingAnchor constraintEqualToAnchor:v.trailingAnchor], _chipHeight,
        [_hints.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12], [_hints.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12], [_hints.bottomAnchor constraintEqualToAnchor:_chipBox.topAnchor constant:-4], _hintHeight,
        [_mic.trailingAnchor constraintEqualToAnchor:_input.trailingAnchor constant:-2], [_mic.bottomAnchor constraintEqualToAnchor:_input.bottomAnchor], [_mic.widthAnchor constraintEqualToConstant:36], [_mic.heightAnchor constraintEqualToConstant:38],
        _stripHeight, [_strip.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12], [_strip.bottomAnchor constraintEqualToAnchor:_input.topAnchor constant:-6],
        [_plus.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:10], [_plus.bottomAnchor constraintEqualToAnchor:_input.bottomAnchor], [_plus.widthAnchor constraintEqualToConstant:38], [_plus.heightAnchor constraintEqualToConstant:38],
        [_input.leadingAnchor constraintEqualToAnchor:_plus.trailingAnchor constant:8], [_input.trailingAnchor constraintEqualToAnchor:_send.leadingAnchor constant:-8], [_input.bottomAnchor constraintEqualToAnchor:v.keyboardLayoutGuide.topAnchor constant:-8],
        [_send.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12], [_send.bottomAnchor constraintEqualToAnchor:_input.bottomAnchor], [_send.widthAnchor constraintEqualToConstant:44], [_send.heightAnchor constraintEqualToConstant:38],
        [_down.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14], [_down.bottomAnchor constraintEqualToAnchor:_table.bottomAnchor constant:-10], [_down.widthAnchor constraintEqualToConstant:44], [_down.heightAnchor constraintEqualToConstant:44],
        [_hint.leadingAnchor constraintEqualToAnchor:_input.leadingAnchor constant:15], [_hint.centerYAnchor constraintEqualToAnchor:_input.centerYAnchor]]];
    _state = [UILabel new]; _state.numberOfLines = 2; _state.textAlignment = NSTextAlignmentCenter; self.navigationItem.titleView = _state; _state.userInteractionEnabled = YES; [_state addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rename)]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:kChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(bottom) name:UIKeyboardDidShowNotification object:nil];
    _input.text = Drafts()[self.sid] ?: @""; _hint.hidden = _input.text.length > 0; [self seen]; [self head]; [_table reloadData]; _shown = [self.session[@"log"] count];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (_input.text.length) { CGFloat h = [_input sizeThatFits:CGSizeMake(_input.bounds.size.width, 9999)].height; _height.constant = MIN(MAX(38, h), 150); } }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [self seen]; UIApplication.sharedApplication.idleTimerDisabled = NO; [_ear stop]; [self micLook]; }
- (void)seen { if (self.session) Seen()[self.sid] = LogSize(self.session); }
- (void)rename { if (self.session) AskName(self, self.session); }
- (void)scrollViewDidScroll:(UIScrollView *)s { BOOL up = s.contentSize.height - s.contentOffset.y - s.bounds.size.height > 150; if ((_down.alpha > 0) != up) [UIView animateWithDuration:.2 animations:^{ self->_down.alpha = up; }]; }
- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a]; NSInteger f = self.focus - 1; self.focus = 0; if (f < 0 || f >= [_table numberOfRowsInSection:0]) [self bottom];
    else { NSIndexPath *i = [NSIndexPath indexPathForRow:f inSection:0]; [_table scrollToRowAtIndexPath:i atScrollPosition:UITableViewScrollPositionMiddle animated:NO]; UIView *c = [_table cellForRowAtIndexPath:i].contentView; c.backgroundColor = [WARN colorWithAlphaComponent:.25]; [UIView animateWithDuration:1.5 delay:.5 options:UIViewAnimationOptionAllowUserInteraction animations:^{ c.backgroundColor = UIColor.clearColor; } completion:nil]; }
    // Lets Siri, Search and the Shortcuts app open this session.
    NSUserActivity *u = [[NSUserActivity alloc] initWithActivityType:@"com.cloudcodeipx.open"]; u.title = [@"Open " stringByAppendingString:self.session[@"name"] ?: @"session"]; u.userInfo = @{@"session": self.sid}; u.requiredUserInfoKeys = [NSSet setWithObject:@"session"]; u.eligibleForSearch = u.eligibleForPrediction = YES; u.persistentIdentifier = self.sid; self.userActivity = u; [u becomeCurrent];
}
- (void)head {
    NSDictionary *s = self.session; NSString *st = Core.it.status ?: StateWord(s[@"state"]); BOOL closed = [s[@"state"] isEqual:@"closed"];
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[s[@"name"] ?: @"" stringByAppendingString:@"\n"] attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold]}];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:st attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: Core.it.status ? UIColor.secondaryLabelColor : StateColor(s[@"state"])}]];
    [self drawChips]; _state.attributedText = t; [_state sizeToFit]; __weak Chat *me = self; NSString *sid = self.sid;
    UIAction *(^act)(NSString *, NSString *, NSString *) = ^(NSString *title, NSString *img, NSString *what) { return [UIAction actionWithTitle:title image:[UIImage systemImageNamed:img] identifier:nil handler:^(UIAction *a) { [Core.it post:@{@"s": sid, @"do": what} done:^(id j, NSString *p) { if (p) Problem(me, p); }]; }]; };
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:SessionMenu(self, s)]; more.accessibilityLabel = @"More";
    UIBarButtonItem *stop = [[UIBarButtonItem alloc] initWithPrimaryAction:act(@"Stop", @"stop.circle", @"stop")]; stop.accessibilityLabel = @"Stop"; stop.enabled = !closed;
    UIBarButtonItem *files = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"] style:UIBarButtonItemStylePlain target:self action:@selector(files)]; files.accessibilityLabel = @"Project files";
    self.navigationItem.rightBarButtonItems = @[more, files, stop];
}
- (void)files { ShowPage(self, @"files", self.sid); }
- (void)look:(NSString *)p { Viewer *f = [Viewer new]; f.where = @{@"s": self.sid}; f.path = p; [_input resignFirstResponder]; Sheet(self, f); }
// Small buttons above the input: the choices the session's plugin offers, such as mode, model and effort.
- (void)drawChips {
    NSDictionary *s = self.session; NSArray *all = TypeOf(s[@"type"])[@"options"]; NSDictionary *own = s[@"options"], *usual = Core.it.settings[@"options"][s[@"type"]]; NSString *now = [NSString stringWithFormat:@"%@%@%lu", own, usual, (unsigned long)all.count]; if ([now isEqual:_chipsNow]) return; _chipsNow = now;     // redrawing would close an open menu
    for (UIView *v in _chips.arrangedSubviews.copy) [v removeFromSuperview]; __weak Chat *me = self; NSString *sid = self.sid; _chipHeight.constant = all.count ? 28 : 0;
    for (NSDictionary *q in all) {
        NSString *oid = q[@"id"], *v = own[oid] ?: usual[oid] ?: @""; UIButtonConfiguration *k = UIButtonConfiguration.grayButtonConfiguration; k.image = [UIImage systemImageNamed:q[@"icon"] ?: @"slider.horizontal.3" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11]]; k.imagePadding = 4; k.cornerStyle = UIButtonConfigurationCornerStyleCapsule; k.contentInsets = NSDirectionalEdgeInsetsMake(4, 10, 4, 10);
        k.attributedTitle = [[NSAttributedString alloc] initWithString:NameOf(q[@"choices"], v) attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13]}]; k.baseForegroundColor = [v isEqual:@"all"] ? WARN : v.length ? ACCENT : UIColor.secondaryLabelColor;
        UIButton *b = [UIButton buttonWithConfiguration:k primaryAction:nil]; b.showsMenuAsPrimaryAction = YES; b.accessibilityLabel = [NSString stringWithFormat:@"%@: %@", q[@"name"], NameOf(q[@"choices"], v)]; NSMutableArray *items = [NSMutableArray new];
        for (NSArray *c in q[@"choices"]) { UIAction *a = [UIAction actionWithTitle:c[1] image:nil identifier:nil handler:^(UIAction *x) { Tick(); Do(me, @{@"s": sid, @"set": @{oid: c[0]}}); }]; a.state = [c[0] isEqual:v] ? UIMenuElementStateOn : UIMenuElementStateOff; [items addObject:a]; }
        b.menu = [UIMenu menuWithTitle:q[@"note"] ?: q[@"name"] children:items]; [_chips addArrangedSubview:b];
    }
}
// "/" at the start lists commands, "@" anywhere lists project files.
- (void)type:(NSString *)t { [_input becomeFirstResponder]; if ([t isEqual:@"/"]) _input.text = @"/"; else _input.text = [_input.text stringByAppendingString:_input.text.length && ![_input.text hasSuffix:@" "] ? @" @" : @"@"]; [self textViewDidChange:_input]; }
- (NSRange)token {
    NSString *t = [_input.text substringToIndex:MIN(_input.selectedRange.location, _input.text.length)]; static NSRegularExpression *x; if (!x) x = [NSRegularExpression regularExpressionWithPattern:@"^/[^\\s]*$|(?<=^|\\s)@[^\\s]*$" options:0 error:nil];
    NSTextCheckingResult *m = [x firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]; return m ? m.range : NSMakeRange(NSNotFound, 0);
}
- (void)suggest {
    NSRange r = [self token]; NSUInteger ask = ++_asked; if (r.location == NSNotFound) return [self hints:@[]]; NSString *t = [_input.text substringWithRange:r], *q = [t substringFromIndex:1].lowercaseString; __weak Chat *me = self;
    if ([t hasPrefix:@"/"]) {
        NSMutableArray *a = [NSMutableArray new], *b = [NSMutableArray new]; for (NSDictionary *c in Core.it.commands[self.session[@"type"]]) { NSString *n = [c[@"name"] lowercaseString]; NSArray *row = @[[@"/" stringByAppendingString:c[@"name"]], [c[@"hint"] length] ? [NSString stringWithFormat:@"%@  %@", c[@"hint"], c[@"about"]] : c[@"about"]]; if (!q.length || [n hasPrefix:q]) [a addObject:row]; else if ([n containsString:q]) [b addObject:row]; }
        return [self hints:[a arrayByAddingObjectsFromArray:b]];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 7), dispatch_get_main_queue(), ^{
        Chat *c = me; if (!c || c->_asked != ask) return; [Core.it files:@"GET" where:@{@"s": c.sid, @"find": q} path:@"" body:nil done:^(NSData *d, NSString *p) {
            Chat *k = me; if (!k || k->_asked != ask) return; NSMutableArray *rows = [NSMutableArray new]; if (!p) for (NSString *f in [NSJSONSerialization JSONObjectWithData:d options:0 error:nil][@"found"]) [rows addObject:@[[@"@" stringByAppendingString:f], @"Project file"]]; [k hints:rows]; }]; });
}
- (void)hints:(NSArray *)rows { _hints.rows = rows; _hints.hidden = !rows.count; _hintHeight.constant = MIN(rows.count, 4.5) * 48; [_hints reloadData]; if (rows.count) [_hints setContentOffset:CGPointZero]; }
- (void)complete:(NSString *)t {
    NSRange r = [self token]; if (r.location == NSNotFound) return; if ([t hasPrefix:@"@"] && [t containsString:@" "]) t = [NSString stringWithFormat:@"@\"%@\"", [t substringFromIndex:1]]; t = [t stringByAppendingString:@" "];
    _input.text = [_input.text stringByReplacingCharactersInRange:r withString:t]; _input.selectedRange = NSMakeRange(r.location + t.length, 0); [self textViewDidChange:_input];
}
- (void)dictate { Tick(); if (_ear.on) { [_ear stop]; [self micLook]; } else { _before = _input.text; [_ear start]; for (int i = 1; i < 8; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i * NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ [self micLook]; }); } }
- (void)heard:(NSString *)t { _input.text = _before.length ? [NSString stringWithFormat:@"%@ %@", _before, t] : t; [self textViewDidChange:_input]; [self micLook]; }
- (void)micLook { UIButtonConfiguration *k = _mic.configuration; k.image = [UIImage systemImageNamed:_ear.on ? @"mic.fill" : @"mic"]; k.baseForegroundColor = _ear.on ? UIColor.systemRedColor : UIColor.secondaryLabelColor; _mic.configuration = k; _hint.text = _ear.on ? @"Listening…" : @"Type here"; }
- (void)chooseFiles { UIDocumentPickerViewController *c = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem] asCopy:YES]; c.allowsMultipleSelection = YES; c.delegate = self; [self presentViewController:c animated:YES completion:nil]; }
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { for (NSURL *u in urls) [self attachFile:u]; }
- (void)attachFile:(NSURL *)u {
    NSNumber *z = nil; [u getResourceValue:&z forKey:NSURLFileSizeKey error:nil]; NSString *n = u.lastPathComponent; if (z.doubleValue > 20e6) return Alert(self, @"File not added", @"Files can be up to 20 MB."); NSData *d = [NSData dataWithContentsOfURL:u]; if (!d) return Alert(self, @"File not added", @"It could not be read.");
    UIImage *i = [@[@"jpg", @"jpeg", @"png", @"heic", @"webp", @"gif"] containsObject:n.pathExtension.lowercaseString] ? [UIImage imageWithData:d] : nil; if (i) return [self attach:i]; Item *x = [Item new]; x.data = d; x.name = n; [self add:x];
}
- (void)add:(Item *)x { if (_pictures.count >= 5) return Alert(self, @"Not added", @"Up to 5 photos and files can be sent at once."); [_pictures addObject:x]; [self strip]; [self.view layoutIfNeeded]; [self bottom]; }
// Go back to one of your messages: what came after it is removed, and its text returns to the input.
- (void)back:(NSDictionary *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Go back to this message?" message:@"It and everything after it is removed from this session. Its text goes back into the input.\n\nFiles can also be put back as they were. Only changes made by Claude's own edits are undone, not those made by commands." preferredStyle:UIAlertControllerStyleActionSheet];
    void (^go)(BOOL) = ^(BOOL files) { [Core.it post:@{@"s": self.sid, @"back": @{@"entry": m[@"id"], @"files": @(files)}} done:^(NSDictionary *j, NSString *p) { if (p) return Alert(self, @"Could not go back", p); self.input.text = j[@"text"] ?: @""; [self textViewDidChange:self.input]; if ([j[@"note"] length]) Alert(self, @"Done", j[@"note"]); }]; };
    [a addAction:[UIAlertAction actionWithTitle:@"Conversation only" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { go(NO); }]]; [a addAction:[UIAlertAction actionWithTitle:@"Conversation and files" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { go(YES); }]]; [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]]; [self presentViewController:a animated:YES completion:nil];
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)t contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)i point:(CGPoint)p {
    NSArray *log = self.session[@"log"]; if (i.row >= (NSInteger)log.count) return nil; NSDictionary *m = log[i.row], *f = m[@"fold"]; NSString *text = Clean(f ? [NSString stringWithFormat:@"%@\n%@", Text(m), f[@"text"] ?: @""] : Text(m)); __weak Chat *me = self; NSString *sid = self.sid;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray *x) {
        NSMutableArray *k = [@[[UIAction actionWithTitle:@"Copy" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) { UIPasteboard.generalPasteboard.string = text; }], [UIAction actionWithTitle:@"Share" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a) { if (me) Share(me, @[text]); }]] mutableCopy];
        if (m[@"in"] && m[@"id"]) {
            [k addObject:[UIAction actionWithTitle:@"Go back to here" image:[UIImage systemImageNamed:@"arrow.uturn.backward"] identifier:nil handler:^(UIAction *a) { [me back:m]; }]];
            [k addObject:[UIAction actionWithTitle:@"New session from here" image:[UIImage systemImageNamed:@"arrow.triangle.branch"] identifier:nil handler:^(UIAction *a) { [Core.it post:@{@"s": sid, @"back": @{@"entry": m[@"id"], @"fork": @YES}} done:^(NSDictionary *j, NSString *p) { if (p) { if (me) Problem(me, p); return; } if (j[@"text"]) Drafts()[j[@"id"]] = j[@"text"]; if (me) ShowPage(me, @"open", j[@"id"]); }]; }]];
        } return [UIMenu menuWithChildren:k]; }];
}
- (void)camera {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) return Alert(self, @"No camera", @"The camera cannot be used right now.");
    UIImagePickerController *c = [UIImagePickerController new]; c.sourceType = UIImagePickerControllerSourceTypeCamera; c.delegate = self; [self presentViewController:c animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)c didFinishPickingMediaWithInfo:(NSDictionary *)i { [c dismissViewControllerAnimated:YES completion:nil]; [self attach:i[UIImagePickerControllerOriginalImage]]; }
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)c { [c dismissViewControllerAnimated:YES completion:nil]; }
- (void)choose {
    PHPickerConfiguration *k = [PHPickerConfiguration new]; k.selectionLimit = 5; k.filter = PHPickerFilter.imagesFilter;
    PHPickerViewController *c = [[PHPickerViewController alloc] initWithConfiguration:k]; c.delegate = self; [self presentViewController:c animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)c didFinishPicking:(NSArray<PHPickerResult *> *)all {
    [c dismissViewControllerAnimated:YES completion:nil]; __weak Chat *me = self;
    for (PHPickerResult *r in all) [r.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id i, NSError *e) { dispatch_async(dispatch_get_main_queue(), ^{ if (i) [me attach:i]; else if (me) Alert(me, @"Photo not added", e.localizedDescription ?: @"It could not be read."); }); }];
}
- (void)attach:(UIImage *)i {           // made smaller first: larger pictures only cost more, Claude scales them down anyway
    if (!i) return;
    CGFloat k = MIN(1, 1568 / MAX(i.size.width * i.scale, i.size.height * i.scale)); CGSize z = CGSizeMake(round(i.size.width * i.scale * k), round(i.size.height * i.scale * k)); UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new]; f.scale = 1; f.opaque = YES;
    Item *x = [Item new]; x.image = [[[UIGraphicsImageRenderer alloc] initWithSize:z format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [i drawInRect:CGRectMake(0, 0, z.width, z.height)]; }]; [self add:x];
}
- (void)strip {                         // the photos waiting to be sent; tap one to take it out
    for (UIView *v in _strip.arrangedSubviews.copy) [v removeFromSuperview]; __weak Chat *me = self;
    for (Item *i in _pictures) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; if (i.image) [b setImage:i.image forState:UIControlStateNormal]; else { [b setTitle:i.name forState:UIControlStateNormal]; [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal]; b.titleLabel.font = [UIFont systemFontOfSize:9]; b.titleLabel.numberOfLines = 4; b.backgroundColor = UIColor.tertiarySystemFillColor; } b.imageView.contentMode = UIViewContentModeScaleAspectFill; b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill; b.contentVerticalAlignment = UIControlContentVerticalAlignmentFill; b.layer.cornerRadius = 8; b.clipsToBounds = YES; b.accessibilityLabel = @"Remove photo"; [b.widthAnchor constraintEqualToConstant:56].active = YES;
        UIImageView *x = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark.circle.fill"]]; x.tintColor = UIColor.whiteColor; x.backgroundColor = [UIColor colorWithWhite:0 alpha:.5]; x.layer.cornerRadius = 9; x.frame = CGRectMake(36, 2, 18, 18); [b addSubview:x];
        [b addAction:[UIAction actionWithHandler:^(UIAction *a) { Chat *c = me; if (!c || c->_sending) return; [c->_pictures removeObject:i]; [c strip]; }] forControlEvents:UIControlEventTouchUpInside]; [_strip addArrangedSubview:b];
    }
    _stripHeight.constant = _pictures.count ? 56 : 0;
}
- (void)changed:(NSNotification *)n {
    if (n.object && ![n.object isEqual:self.sid]) return;
    if (!self.session) { if (!Core.it.status) [self.navigationController popToRootViewControllerAnimated:YES]; return; }
    if (_due) return; _due = YES;       // many small pieces of output: redraw at most 10 times a second
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ self->_due = NO; [self redraw]; });
}
- (void)redraw {
    if (!self.session) return;
    NSString *st = self.session[@"state"]; UIApplication.sharedApplication.idleTimerDisabled = Pref(@"awake") && self.view.window && [st isEqual:@"busy"];
    if (self.view.window) [self seen]; [self head]; CGFloat low = _table.contentSize.height - _table.contentOffset.y - _table.bounds.size.height; NSUInteger n = [self.session[@"log"] count];
    [UIView performWithoutAnimation:^{ [self->_table reloadData]; [self->_table layoutIfNeeded]; }];
    if (low < 80 || n != _shown) [self bottom];
    _shown = n;
}
- (void)bottom { NSInteger n = [_table numberOfRowsInSection:0]; if (n) [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n - 1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:NO]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [self.session[@"log"] count]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    Entry *c = [t dequeueReusableCellWithIdentifier:@"e" forIndexPath:i]; NSArray *log = self.session[@"log"]; __weak Chat *me = self; BOOL md = NO;
    for (NSDictionary *t in Core.it.types) if ([t[@"name"] isEqual:self.session[@"type"]]) md = [t[@"markdown"] boolValue];
    if (i.row >= (NSInteger)log.count) return c;      // just removed by going back
    NSString *fid = log[i.row][@"fold"][@"id"]; c.sid = self.sid; c.look = ^(NSString *p) { [me look:p]; };
    c.toggle = ^{ Chat *k = me; if (!k || !fid) return; if ([k->_open containsObject:fid]) [k->_open removeObject:fid]; else [k->_open addObject:fid]; [UIView performWithoutAnimation:^{ [k.table reloadData]; [k.table layoutIfNeeded]; }]; };
    NSDictionary *next = i.row + 1 < (NSInteger)log.count ? log[i.row + 1] : nil; c.tools = md && (next ? next[@"in"] != nil : ![self.session[@"state"] isEqual:@"busy"]); c.share = ^(NSString *w) { if (me) Share(me, @[w]); };
    [c show:log[i.row] active:i.row == (NSInteger)log.count - 1 && ![self.session[@"state"] isEqual:@"closed"] && !Core.it.status markdown:md open:fid && [_open containsObject:fid] != (Pref(@"expand") == 1)];
    c.pick = ^(NSString *w) { [me say:w]; }; return c;
}
- (void)say:(NSString *)t { [self say:t files:@[]]; }
- (void)say:(NSString *)t files:(NSArray *)names {
    __weak Chat *me = self; NSMutableDictionary *m = [@{@"s": self.sid, @"in": t} mutableCopy]; if (names.count) m[@"files"] = names;
    [Core.it post:m done:^(id j, NSString *p) { Chat *c = me; if (!c) return; if (names.count) { c->_sending = NO; c->_send.enabled = YES; if (!p) { [c->_pictures removeAllObjects]; [c strip]; } } if (!p) return; if (!c.input.text.length) { c.input.text = t; [c textViewDidChange:c.input]; } Problem(c, p); }];
}
- (void)send {
    NSString *t = _input.text; BOOL empty = ![t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length; if (_sending || (empty && !_pictures.count)) return;
    Tick(); [_ear stop]; [self micLook];
    _input.text = @""; [self textViewDidChange:_input]; if (!_pictures.count) return [self say:t];
    // First save the photos in the project's Photos folder, then send their names with the text.
    _sending = YES; _send.enabled = NO; NSDateFormatter *f = [NSDateFormatter new]; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HHmmss-SSS"; NSString *stamp = [f stringFromDate:NSDate.date];
    NSMutableArray *names = [NSMutableArray new]; __block NSString *bad = nil; dispatch_group_t g = dispatch_group_create(); __weak Chat *me = self;
    for (NSUInteger i = 0; i < _pictures.count; i++) { Item *x = _pictures[i]; NSString *n = x.image ? [NSString stringWithFormat:@"Photos/%@-%lu.jpg", stamp, (unsigned long)i + 1] : [NSString stringWithFormat:@"Files/%@-%lu/%@", stamp, (unsigned long)i + 1, x.name]; [names addObject:n]; dispatch_group_enter(g); [Core.it files:@"POST" session:self.sid path:n body:x.data ?: UIImageJPEGRepresentation(x.image, .8) done:^(NSData *d, NSString *p) { if (p) bad = p; dispatch_group_leave(g); }]; }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ Chat *c = me; if (!c) return; if (!bad) return [c say:t files:names]; c->_sending = NO; c->_send.enabled = YES; if (!c.input.text.length) { c.input.text = t; [c textViewDidChange:c.input]; } Problem(c, bad); });
}
- (void)textViewDidChange:(UITextView *)t { Drafts()[self.sid] = t.text; _hint.hidden = t.text.length > 0; CGFloat h = [t sizeThatFits:CGSizeMake(t.bounds.size.width, 9999)].height; _height.constant = MIN(MAX(38, h), 150); t.scrollEnabled = h > 150; [self suggest]; }
@end

#pragma mark Settings
static void Keep(NSString *k, NSInteger v) { [NSUserDefaults.standardUserDefaults setInteger:v forKey:k]; }
static void Look(void) { UIUserInterfaceStyle s = Pref(@"look") == 1 ? UIUserInterfaceStyleLight : Pref(@"look") == 2 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified; for (UIWindow *w in UIApplication.sharedApplication.windows) w.overrideUserInterfaceStyle = s; }
// One value out of several. pairs: @[value, name]
static void Choose(Page *from, NSString *title, NSString *note, NSArray<NSArray *> *pairs, id (^now)(void), void (^set)(id)) {
    [from.navigationController pushViewController:NewPage(title, ^(Page *p) {
        NSMutableArray *rows = [NSMutableArray new]; __weak Page *w = p;
        for (NSArray *k in pairs) { Row *r = R(k[1], nil, nil, ^(BOOL on) { set(k[0]); [w again]; }); r.check = [k[0] isEqual:now()]; [rows addObject:r]; }
        return @[@[@"", note ?: @"", rows]];
    }) animated:YES];
}
static NSString *NameOf(NSArray<NSArray *> *pairs, id v) { for (NSArray *k in pairs) if ([k[0] isEqual:v]) return k[1]; return pairs.firstObject[1]; }
static void SetCore(UIViewController *v, NSDictionary *d) { NSMutableDictionary *m = [Core.it.settings mutableCopy] ?: [NSMutableDictionary new]; if (!d[@"options"]) [m addEntriesFromDictionary:d]; Core.it.settings = m; Do(v, @{@"settings": d}); }

// The phone's own message tones and ringtones: @[group, @[@[path, name], …]]
static NSArray *Tones(void) {
    static NSArray *all; if (all) return all; NSMutableArray *o = [NSMutableArray new]; NSFileManager *f = NSFileManager.defaultManager;
    NSDictionary *old = @{@"sms-received1": @"Tri-tone", @"sms-received2": @"Chime", @"sms-received3": @"Glass", @"sms-received4": @"Horn", @"sms-received5": @"Bell", @"sms-received6": @"Electronic"};
    void (^add)(NSString *, NSArray *) = ^(NSString *title, NSArray *dirs) {
        NSMutableArray *k = [NSMutableArray new];
        for (NSString *d in dirs) for (NSString *n in [f contentsOfDirectoryAtPath:d error:nil]) { NSString *b = n.stringByDeletingPathExtension; if (![@[@"m4r", @"caf"] containsObject:n.pathExtension] || ([d hasSuffix:@"/UISounds"] && !old[b])) continue; [k addObject:@[[d stringByAppendingPathComponent:n], old[b] ?: [b stringByReplacingOccurrencesOfString:@"_" withString:@" "]]]; }
        [k sortUsingComparator:^(NSArray *a, NSArray *b) { return [a[1] localizedStandardCompare:b[1]]; }]; if (k.count) [o addObject:@[title, k]];
    };
    add(@"Message tones", @[@"/System/Library/PrivateFrameworks/ToneLibrary.framework/AlertTones/Modern"]); add(@"Classic message tones", @[@"/System/Library/Audio/UISounds", @"/System/Library/Audio/UISounds/New"]); add(@"Ringtones", @[@"/Library/Ringtones"]);
    return all = o;
}
static NSString *ToneName(NSString *p) { for (NSArray *g in Tones()) for (NSArray *t in g[1]) if ([t[0] isEqual:p]) return t[1]; return @"None"; }
static void Play(NSString *path) {          // picking another tone stops the one that is playing
    static SystemSoundID s; if (s) { AudioServicesDisposeSystemSoundID(s); s = 0; }
    if (path.length && AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &s) == 0) AudioServicesPlaySystemSound(s);
}
static UIViewController *TonePage(void) {
    return NewPage(@"Tone", ^(Page *p) {
        NSMutableArray *o = [NSMutableArray new]; __weak Page *w = p; NSString *now = Core.it.settings[@"tone"];
        Row *none = R(@"None", nil, nil, ^(BOOL on) { Play(nil); SetCore(w, @{@"tone": @""}); [w again]; }); none.check = !now.length; [o addObject:@[@"", @"", @[none]]];
        for (NSArray *g in Tones()) { NSMutableArray *rows = [NSMutableArray new]; for (NSArray *t in g[1]) { Row *r = R(t[1], nil, nil, ^(BOOL on) { Play(t[0]); SetCore(w, @{@"tone": t[0]}); [w again]; }); r.check = [t[0] isEqual:now]; [rows addObject:r]; } [o addObject:@[g[0], @"", rows]]; }
        return o;
    });
}
static UIViewController *SettingsPage(void) {
    return NewPage(@"Settings", ^(Page *p) {
        NSMutableArray *o = [NSMutableArray new]; __weak Page *w = p; NSDictionary *k = Core.it.settings; UINavigationController *n = p.navigationController;
        NSArray *looks = @[@[@0, @"System"], @[@1, @"Light"], @[@2, @"Dark"]], *sizes = @[@[@1, @"Small"], @[@0, @"Normal"], @[@2, @"Large"], @[@3, @"Larger"]];
        for (NSDictionary *t in Core.it.types) {
            NSMutableArray *rows = [NSMutableArray new];
            for (NSDictionary *q in t[@"options"]) {
                NSString *type = t[@"name"], *oid = q[@"id"]; id (^now)(void) = ^{ return (id)(Core.it.settings[@"options"][type][oid] ?: @""); };
                [rows addObject:R(q[@"name"], NameOf(q[@"choices"], now()), q[@"icon"] ?: @"slider.horizontal.3", ^(BOOL on) { Choose(w, q[@"name"], q[@"note"], q[@"choices"], now, ^(id v) { SetCore(w, @{@"options": @{type: @{oid: v}}}); }); })];
            }
            if (rows.count) [o addObject:@[t[@"name"], @"For new sessions, and open ones where you chose nothing else.", rows]]; NSMutableArray *more = [NSMutableArray new];
            if ([t[@"places"] containsObject:@"skills"]) [more addObject:R(@"Skills", @"", @"wand.and.stars", ^(BOOL on) { [w.navigationController pushViewController:SkillsPage() animated:YES]; })];
            if ([t[@"calls"] containsObject:@"connectors"]) [more addObject:R(@"Connectors", @"", @"link", ^(BOOL on) { [w.navigationController pushViewController:ConnectorsPage(nil) animated:YES]; })];
            if ([t[@"places"] containsObject:@"memory"]) [more addObject:R(@"Memory", @"", @"brain", ^(BOOL on) { [w.navigationController pushViewController:MemoryPage() animated:YES]; })];
            if (more.count) { NSString *type = t[@"name"]; [more addObject:R(@"Usage", @"", @"chart.bar", ^(BOOL on) { NSString *sid = nil; for (NSDictionary *x in Core.it.sessions) if ([x[@"type"] isEqual:type] && ![x[@"state"] isEqual:@"closed"]) sid = x[@"id"]; [w.navigationController pushViewController:UsagePage(sid) animated:YES]; })]; [o addObject:@[@"", @"", more]]; }
        }
        if (k) [o addObject:@[@"Notifications", @"Used whenever a session needs you, also when this app is closed. The silent switch mutes the tone.", @[
            R(@"Tone", ToneName(k[@"tone"]), @"bell", ^(BOOL on) { [w.navigationController pushViewController:TonePage() animated:YES]; }),
            S(@"Rumble", @"iphone.radiowaves.left.and.right", [k[@"rumble"] boolValue], ^(BOOL on) { SetCore(w, @{@"rumble": @(on)}); }),
            S(@"Banner", @"rectangle.topthird.inset.filled", [k[@"banner"] boolValue], ^(BOOL on) { SetCore(w, @{@"banner": @(on)}); }),
            S(@"When finished too", @"flag.checkered", [k[@"finished"] boolValue], ^(BOOL on) { SetCore(w, @{@"finished": @(on)}); }),
            R(@"Try it now", nil, @"play.circle", ^(BOOL on) { Do(w, @{@"attention": @YES}); })]]];
        [o addObject:@[@"Appearance", @"", @[
            R(@"Colour theme", NameOf(looks, @(Pref(@"look"))), @"circle.lefthalf.filled", ^(BOOL on) { Choose(w, @"Colour theme", nil, looks, ^{ return (id)@(Pref(@"look")); }, ^(id v) { Keep(@"look", [v integerValue]); Look(); [Core.it tell:nil]; }); }),
            R(@"Text size", NameOf(sizes, @(Pref(@"size"))), @"textformat.size", ^(BOOL on) { Choose(w, @"Text size", @"For the text in sessions.", sizes, ^{ return (id)@(Pref(@"size")); }, ^(id v) { Keep(@"size", [v integerValue]); [Core.it tell:nil]; }); }),
            S(@"Open tool results", @"rectangle.expand.vertical", Pref(@"expand") == 1, ^(BOOL on) { Keep(@"expand", on); })]]];
        [o addObject:@[@"General", @"", @[
            S(@"Touch feedback", @"hand.tap", Pref(@"haptics") != 1, ^(BOOL on) { Keep(@"haptics", !on); }),
            R(@"Dictation", [NSUserDefaults.standardUserDefaults stringForKey:@"speech"] ?: @"Automatic", @"mic", ^(BOOL on) {
                NSMutableArray *k = [NSMutableArray new]; for (NSLocale *x in SFSpeechRecognizer.supportedLocales) [k addObject:@[x.localeIdentifier, [NSLocale.currentLocale localizedStringForLocaleIdentifier:x.localeIdentifier] ?: x.localeIdentifier]]; [k sortUsingComparator:^(NSArray *a, NSArray *b) { return [a[1] localizedStandardCompare:b[1]]; }]; [k insertObject:@[@"", @"Phone's own"] atIndex:0];
                Choose(w, @"Dictation language", nil, k, ^{ return (id)([NSUserDefaults.standardUserDefaults stringForKey:@"speech"] ?: @""); }, ^(id v) { if ([v length]) [NSUserDefaults.standardUserDefaults setObject:v forKey:@"speech"]; else [NSUserDefaults.standardUserDefaults removeObjectForKey:@"speech"]; [Core.it tell:nil]; }); }),
            S(@"Stay on while busy", @"sun.max", Pref(@"awake") == 1, ^(BOOL on) { Keep(@"awake", on); })]]];
        NSMutableArray *closed = [NSMutableArray new]; for (NSDictionary *s in Core.it.sessions) if ([s[@"state"] isEqual:@"closed"]) [closed addObject:s[@"id"]];
        Row *del = R(@"Delete closed sessions", nil, @"trash", closed.count ? ^(BOOL on) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete %lu closed session%@?", (unsigned long)closed.count, closed.count == 1 ? @"" : @"s"] message:@"Their history is deleted too. Project folders are kept." preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]]; [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { for (NSString *sid in closed) Do(w, @{@"s": sid, @"do": @"remove"}); }]]; [w presentViewController:a animated:YES completion:nil];
        } : nil); del.red = closed.count > 0; [o addObject:@[@"Data", @"", @[del]]];
        [o addObject:@[@"About", @"Unofficial. Not made or supported by Anthropic.", @[R(@"Version", NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"], nil, nil), R(@"Core", Core.it.status ?: @"Connected", nil, nil)]]];
        (void)n; return o;
    });
}

#pragma mark Session list
@interface List : UITableViewController <UITableViewDragDelegate, UITableViewDropDelegate, UISearchResultsUpdating>
@end
@implementation List { BOOL _due; NSArray<NSArray *> *_hits; NSInteger _focus; }        // _hits: what a search found: session, entry number, text
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Sessions"; self.tableView.dragDelegate = self; self.tableView.dropDelegate = self; self.tableView.dragInteractionEnabled = YES; self.tableView.backgroundColor = BG; self.navigationController.navigationBar.prefersLargeTitles = YES;
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)]; add.accessibilityLabel = @"New session"; self.navigationItem.rightBarButtonItem = add;
    UIBarButtonItem *gear = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"gearshape"] style:UIBarButtonItemStylePlain target:self action:@selector(settings)]; gear.accessibilityLabel = @"Settings"; self.navigationItem.leftBarButtonItem = gear;
    UISearchController *find = [[UISearchController alloc] initWithSearchResultsController:nil]; find.searchResultsUpdater = self; find.obscuresBackgroundDuringPresentation = NO; find.searchBar.placeholder = @"Search all sessions"; self.navigationItem.searchController = find; self.definesPresentationContext = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:kChanged object:nil]; [self changed:nil];
}
- (void)changed:(NSNotification *)n {
    for (NSDictionary *s in Core.it.sessions) if (!Seen()[s[@"id"]]) Seen()[s[@"id"]] = LogSize(s);
    if (_due) return; _due = YES; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ self->_due = NO; [self redraw]; });
}
// Nothing for a row whose session was deleted a moment ago: the list is redrawn a little later than its data changes.
- (NSDictionary *)at:(NSIndexPath *)i { NSArray *a = _hits ?: (NSArray *)Core.it.sessions; return i.row >= (NSInteger)a.count ? nil : _hits ? _hits[i.row][0] : a[i.row]; }
- (void)redraw {
    // Redrawing would cancel a swipe or a drag, so wait until the finger is gone.
    if (self.tableView.hasActiveDrag || self.tableView.isEditing) { [self performSelector:@selector(changed:) withObject:nil afterDelay:.4]; return; }
    [self.tableView reloadData]; self.navigationItem.rightBarButtonItem.enabled = !Core.it.status;
    UILabel *l = [UILabel new]; l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.secondaryLabelColor; l.text = Core.it.status ?: _hits ? (Core.it.status ?: @"Nothing found.") : @"No sessions yet.\nTap + to start one.";
    self.tableView.backgroundView = Core.it.status || !(_hits ?: (NSArray *)Core.it.sessions).count ? l : nil; self.tableView.tableFooterView = [UIView new];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)c {
    NSString *q = [c.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; if (q.length < 2) { _hits = nil; return [self redraw]; } NSMutableArray *names = [NSMutableArray new], *o = [NSMutableArray new]; NSStringCompareOptions any = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    for (NSDictionary *s in Core.it.sessions) {
        if ([s[@"name"] rangeOfString:q options:any].length) [names addObject:@[s, @0, @"Session"]]; NSArray *log = s[@"log"]; int per = 0;
        for (NSInteger i = log.count - 1; i >= 0 && per < 20; i--) { NSString *t = [Text(log[i]) stringByAppendingFormat:@"\n%@", log[i][@"fold"][@"text"] ?: @""]; NSRange r = [t rangeOfString:q options:any]; if (!r.length) continue; per++;
            NSUInteger a = r.location > 20 ? r.location - 20 : 0; if (a) { NSRange sp = [t rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet options:0 range:NSMakeRange(a, r.location - a)]; a = sp.length ? NSMaxRange(sp) : r.location; } NSUInteger b = MIN(t.length, NSMaxRange(r) + 90); [o addObject:@[s, @(i + 1), [Clean(!a ? [t substringWithRange:[t rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, b)]] : [@"…" stringByAppendingString:[t substringWithRange:[t rangeOfComposedCharacterSequencesForRange:NSMakeRange(a, b - a)]]]) stringByReplacingOccurrencesOfString:@"\n" withString:@" "]]]; }
    }
    _hits = [names arrayByAddingObjectsFromArray:o]; [self redraw];
}
- (void)settings { UIViewController *p = SettingsPage(); p.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeSettings)]; [self presentViewController:[[UINavigationController alloc] initWithRootViewController:p] animated:YES completion:nil]; }
- (void)closeSettings { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)add {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New session" message:nil preferredStyle:UIAlertControllerStyleActionSheet]; __weak List *me = self;
    for (NSDictionary *t in Core.it.types) [a addAction:[UIAlertAction actionWithTitle:t[@"name"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [me details:t]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]]; [self presentViewController:a animated:YES completion:nil];
}
- (void)details:(NSDictionary *)t {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:t[@"name"] message:@"It gets its own folder with this name, unless you enter another folder." preferredStyle:UIAlertControllerStyleAlert]; __weak List *me = self; __weak UIAlertController *w = a;
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Name (optional)"; f.autocapitalizationType = UITextAutocapitalizationTypeSentences; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Other folder (optional)"; f.autocorrectionType = UITextAutocorrectionTypeNo; f.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Start" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [me start:t[@"name"] name:w.textFields[0].text folder:w.textFields[1].text]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)start:(NSString *)type name:(NSString *)name folder:(NSString *)folder {
    [Core.it post:@{@"new": @{@"type": type, @"name": name ?: @"", @"folder": folder ?: @""}} done:^(NSDictionary *j, NSString *p) { if (p) return Problem(self, p); [self open:j[@"id"] tries:20]; }];
}
- (void)open:(NSString *)sid tries:(int)n {        // the reply can arrive just before the new session does
    if (![Core.it find:sid]) { if (n) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ [self open:sid tries:n - 1]; }); return; }
    Chat *c = [Chat new]; c.sid = sid; c.focus = _focus; _focus = 0; [self.navigationController pushViewController:c animated:YES];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (_hits ?: (NSArray *)Core.it.sessions).count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"s"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"s"]; NSDictionary *s = [self at:i]; if (!s) return [UITableViewCell new];
    c.backgroundColor = UIColor.clearColor; NSDictionary *last = [s[@"log"] lastObject]; NSString *line = [Clean(Text(last)) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; line = last[@"choices"] ? [line componentsSeparatedByString:@"\n"].firstObject : [line componentsSeparatedByString:@"\n"].lastObject;
    line = [[line stringByReplacingOccurrencesOfString:@"[*`#|]+" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, line.length)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    BOOL fresh = LogSize(s).integerValue != Seen()[s[@"id"]].integerValue; c.textLabel.font = fresh ? [UIFont systemFontOfSize:17 weight:UIFontWeightBold] : [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    c.textLabel.text = s[@"name"]; c.detailTextLabel.text = [NSString stringWithFormat:@"%@%@%@", last[@"choices"] ? @"Needs an answer" : StateWord(s[@"state"]), line.length ? @" · " : @"", line]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = [UIImage systemImageNamed:[s[@"state"] isEqual:@"closed"] ? @"circle" : @"circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10]]; c.imageView.tintColor = StateColor(s[@"state"]); if (_hits) c.detailTextLabel.text = _hits[i.row][2]; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; return c;
}
// Swipe left: delete, rename. Swipe right: close or reopen.
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)i {
    NSDictionary *s = _hits ? nil : [self at:i]; if (!s) return nil; __weak List *me = self;
    UIContextualAction *d = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { done(NO); AskDelete(me, s); }]; d.image = [UIImage systemImageNamed:@"trash"];
    UIContextualAction *r = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Rename" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { done(YES); AskName(me, s); }]; r.image = [UIImage systemImageNamed:@"pencil"];
    return [UISwipeActionsConfiguration configurationWithActions:@[d, r]];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)i {
    NSDictionary *s = _hits ? nil : [self at:i]; if (!s) return nil; BOOL closed = [s[@"state"] isEqual:@"closed"]; __weak List *me = self;
    UIContextualAction *a = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:closed ? @"Reopen" : @"Close" handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { done(YES); Do(me, @{@"s": s[@"id"], @"do": closed ? @"open" : @"close"}); }];
    a.image = [UIImage systemImageNamed:closed ? @"play" : @"xmark"]; a.backgroundColor = closed ? ACCENT : UIColor.systemGrayColor; return [UISwipeActionsConfiguration configurationWithActions:@[a]];
}
// Long press: a menu; keep holding and move to rearrange.
- (UIContextMenuConfiguration *)tableView:(UITableView *)t contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)i point:(CGPoint)p {
    NSDictionary *s = _hits ? nil : [self at:i]; if (!s) return nil; __weak List *me = self; return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray *x) { return SessionMenu(me, s); }];
}
- (NSArray<UIDragItem *> *)tableView:(UITableView *)t itemsForBeginningDragSession:(id<UIDragSession>)d atIndexPath:(NSIndexPath *)i { if (_hits || ![self at:i]) return @[]; UIDragItem *x = [[UIDragItem alloc] initWithItemProvider:[NSItemProvider new]]; x.localObject = Core.it.sessions[i.row]; return @[x]; }
- (BOOL)tableView:(UITableView *)t dragSessionIsRestrictedToDraggingApplication:(id<UIDragSession>)d { return YES; }
- (UITableViewDropProposal *)tableView:(UITableView *)t dropSessionDidUpdate:(id<UIDropSession>)d withDestinationIndexPath:(NSIndexPath *)i { return [[UITableViewDropProposal alloc] initWithDropOperation:d.localDragSession ? UIDropOperationMove : UIDropOperationCancel intent:UITableViewDropIntentInsertAtDestinationIndexPath]; }
- (void)tableView:(UITableView *)t performDropWithCoordinator:(id<UITableViewDropCoordinator>)c {}
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)i { return YES; }
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
    NSMutableArray *all = Core.it.sessions; NSMutableDictionary *s = all[a.row]; [all removeObjectAtIndex:a.row]; [all insertObject:s atIndex:b.row]; Do(self, @{@"order": [all valueForKey:@"id"]});
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { [t deselectRowAtIndexPath:i animated:YES]; NSDictionary *s = [self at:i]; if (!s) return; if (_hits) _focus = [_hits[i.row][1] integerValue]; [self open:s[@"id"] tries:0]; }
@end
static void ShowPage(UIViewController *v, NSString *page, NSString *sid) {
    NSDictionary *s = sid ? [Core.it find:sid] : nil; [v.view endEditing:YES];
    if ([page isEqual:@"open"]) { UINavigationController *n = v.navigationController; List *l = n.viewControllers.firstObject; [n popToRootViewControllerAnimated:NO]; [l open:sid tries:30]; }
    else if ([page isEqual:@"share"]) { NSURL *u = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[[s[@"name"] stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByAppendingString:@".md"]]; [WholeText(s) writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:nil]; Share(v, @[u]); }
    else if ([page isEqual:@"files"]) { Files *f = [Files new]; f.where = @{@"s": sid}; f.path = @""; Sheet(v, f); }
    else if ([page isEqual:@"changes"]) { Changes *c = [[Changes alloc] initWithStyle:UITableViewStylePlain]; c.sid = sid; Sheet(v, c); }
    else Sheet(v, [page isEqual:@"usage"] ? UsagePage(sid) : [page isEqual:@"skills"] ? SkillsPage() : [page isEqual:@"memory"] ? MemoryPage() : ConnectorsPage(sid));
}

@interface HCApp : UIResponder <UIApplicationDelegate, UNUserNotificationCenterDelegate>
@property (nonatomic) UIWindow *window;
@end
#ifdef HC_TEST
static void Reason(NSException *e) { [e.description writeToFile:[HC_DATA stringByAppendingString:@"/plugins.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
#endif
@implementation HCApp
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds]; self.window.tintColor = ACCENT;
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[List new]]; [self.window makeKeyAndVisible]; Look();
    UNUserNotificationCenter *n = UNUserNotificationCenter.currentNotificationCenter; n.delegate = self; [n requestAuthorizationWithOptions:UNAuthorizationOptionAlert completionHandler:^(BOOL ok, NSError *e) {}];
#ifdef HC_TEST
    NSSetUncaughtExceptionHandler(&Reason); [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(test) userInfo:nil repeats:YES];
#endif
    return YES;
}
// cloudcode://open?session=ID&text=…  and  cloudcode://new?type=…&name=…&text=…  for the Shortcuts app and other apps. The text is only filled in; you send it.
- (void)go:(NSString *)sid text:(NSString *)t { UINavigationController *n = (id)self.window.rootViewController; [n dismissViewControllerAnimated:NO completion:nil]; [n popToRootViewControllerAnimated:NO]; if (t.length) Drafts()[sid] = t; [(List *)n.viewControllers[0] open:sid tries:50]; }
- (void)link:(NSURL *)u tries:(int)tries {
    if ([u.host isEqual:@"share"]) return [self inbox:tries];
    if (Core.it.status) { if (tries) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ [self link:u tries:tries - 1]; }); return; }
    NSMutableDictionary *q = [NSMutableDictionary new]; for (NSURLQueryItem *i in [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:NO].queryItems) q[i.name] = i.value;
    if ([u.host isEqual:@"open"]) { NSString *sid = q[@"session"]; if (!sid) sid = Core.it.sessions.firstObject[@"id"]; for (NSDictionary *s in Core.it.sessions) if ([s[@"name"] isEqual:sid]) sid = s[@"id"]; if (sid) [self go:sid text:q[@"text"]]; return; }
    if ([u.host isEqual:@"usage"]) { UINavigationController *n = (UINavigationController *)self.window.rootViewController; [n dismissViewControllerAnimated:NO completion:nil]; return ShowPage(n.topViewController, @"usage", nil); }
    if (![u.host isEqual:@"new"]) return; NSString *type = TypeOf(q[@"type"]) ? q[@"type"] : Core.it.types.firstObject[@"name"]; if (!type) return;
    [Core.it post:@{@"new": @{@"type": type, @"name": q[@"name"] ?: @"", @"folder": @""}} done:^(NSDictionary *j, NSString *p) { if (p) Problem(self.window.rootViewController, p); else [self go:j[@"id"] text:q[@"text"]]; }];
}
- (BOOL)application:(UIApplication *)a openURL:(NSURL *)u options:(NSDictionary *)o { if (![u.scheme isEqual:@"cloudcode"]) return NO; [self link:u tries:50]; return YES; }
- (BOOL)application:(UIApplication *)a continueUserActivity:(NSUserActivity *)u restorationHandler:(void (^)(NSArray<id<UIUserActivityRestoring>> *))h { NSString *sid = u.userInfo[@"session"]; if (!sid) return NO; [self go:sid text:nil]; return YES; }
- (void)application:(UIApplication *)a performActionForShortcutItem:(UIApplicationShortcutItem *)i completionHandler:(void (^)(BOOL))done { [self link:[NSURL URLWithString:i.type] tries:50]; done(YES); }
static void RedrawWidget(void);
- (void)applicationWillResignActive:(UIApplication *)a {        // hold the app's icon: new session, or one of the first three
    NSMutableArray *k = [@[[[UIApplicationShortcutItem alloc] initWithType:@"cloudcode://new" localizedTitle:@"New session" localizedSubtitle:nil icon:[UIApplicationShortcutIcon iconWithSystemImageName:@"plus"] userInfo:nil]] mutableCopy];
    for (NSDictionary *s in Core.it.sessions) if (k.count < 4) [k addObject:[[UIApplicationShortcutItem alloc] initWithType:[@"cloudcode://open?session=" stringByAppendingString:s[@"id"]] localizedTitle:s[@"name"] localizedSubtitle:StateWord(s[@"state"]) icon:[UIApplicationShortcutIcon iconWithSystemImageName:@"text.bubble"] userInfo:nil]]; a.shortcutItems = k; RedrawWidget();
}
// What the share menu left in data/inbox: choose a session, then it waits in that session's input.
- (void)inbox:(int)tries {
    NSFileManager *f = NSFileManager.defaultManager; NSString *box = [HC_DATA stringByAppendingString:@"/inbox"], *id = nil; for (NSString *n in [f contentsOfDirectoryAtPath:box error:nil]) if (![n hasPrefix:@"."]) id = n; if (!id) return;
    if (Core.it.status) { if (tries) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ [self inbox:tries - 1]; }); return; }
    static NSString *asking; if ([asking isEqual:id]) return; asking = id; NSString *dir = [box stringByAppendingPathComponent:id], *text = [NSString stringWithContentsOfFile:[dir stringByAppendingString:@"/text"] encoding:NSUTF8StringEncoding error:nil];
    UINavigationController *n = (UINavigationController *)self.window.rootViewController; [n dismissViewControllerAnimated:NO completion:nil];
    void (^give)(NSString *) = ^(NSString *sid) {
        [self go:sid text:text.length ? [Drafts()[sid] length] ? [NSString stringWithFormat:@"%@\n%@", Drafts()[sid], text] : text : nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Chat *c = (Chat *)n.topViewController; if ([c isKindOfClass:Chat.class] && [c.sid isEqual:sid]) for (NSString *x in [[f contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) for (NSString *y in [f contentsOfDirectoryAtPath:[dir stringByAppendingPathComponent:x] error:nil]) [c attachFile:[NSURL fileURLWithPath:[NSString stringWithFormat:@"%@/%@/%@", dir, x, y]]]; [f removeItemAtPath:dir error:nil]; }); };
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Shared with Cloud Code" message:@"Which session is it for?" preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"New session" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [Core.it post:@{@"new": @{@"type": Core.it.types.firstObject[@"name"] ?: @"", @"name": @"", @"folder": @""}} done:^(NSDictionary *j, NSString *p) { if (p) { asking = nil; Problem(n, p); } else give(j[@"id"]); }]; }]];
    for (NSDictionary *s in Core.it.sessions) if (a.actions.count < 9) [a addAction:[UIAlertAction actionWithTitle:s[@"name"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { give(s[@"id"]); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Throw away" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [f removeItemAtPath:dir error:nil]; }]]; [a addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { asking = nil; }]]; [n presentViewController:a animated:YES completion:nil];
}
- (void)applicationDidBecomeActive:(UIApplication *)a { [self inbox:50]; [UNUserNotificationCenter.currentNotificationCenter removeAllDeliveredNotifications]; }
// A tap on a banner opens its session. After a fresh start the core has to answer first.
- (void)userNotificationCenter:(UNUserNotificationCenter *)c didReceiveNotificationResponse:(UNNotificationResponse *)r withCompletionHandler:(void (^)(void))done {
    NSString *sid = r.notification.request.content.userInfo[@"session"]; UINavigationController *n = (id)self.window.rootViewController;
    if (sid.length) { [n dismissViewControllerAnimated:NO completion:nil]; Chat *now = (id)n.topViewController; if (![now isKindOfClass:Chat.class] || ![now.sid isEqual:sid]) { [n popToRootViewControllerAnimated:NO]; [(List *)n.viewControllers[0] open:sid tries:50]; } } done();
}
#ifdef HC_TEST
// Test builds only: data/snap.req holds one step ("verb text"); data/snap.png is the app's own window afterwards.
- (void)test {
    NSString *f = [HC_DATA stringByAppendingString:@"/snap.req"], *q = [NSString stringWithContentsOfFile:f encoding:NSUTF8StringEncoding error:nil]; if (!q) return;
    [NSFileManager.defaultManager removeItemAtPath:f error:nil]; UINavigationController *n = (id)self.window.rootViewController; List *l = n.viewControllers[0]; Chat *c = (id)n.topViewController;
    NSRange sp = [q rangeOfString:@" "]; NSString *v = sp.length ? [q substringToIndex:sp.location] : q, *x = sp.length ? [q substringFromIndex:sp.location + 1] : @"";
    if ([v isEqual:@"add"]) [l add];
    if ([v isEqual:@"hide"]) [n dismissViewControllerAnimated:NO completion:nil];
    if ([v isEqual:@"start"]) { [l details:Core.it.types[x.intValue]]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ [n dismissViewControllerAnimated:NO completion:^{ [l start:Core.it.types[x.intValue][@"name"] name:@"App test" folder:Core.it.types[x.intValue][@"folder"]]; }]; }); }
    if ([v isEqual:@"say"]) { [c.input becomeFirstResponder]; c.input.text = x; [c textViewDidChange:c.input]; [c send]; }
    if ([v isEqual:@"pick"]) { [c.input resignFirstResponder]; Entry *e = (id)[c.table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:[c.table numberOfRowsInSection:0] - 1 inSection:0]]; if ((int)e.stack.arrangedSubviews.count > 3 + x.intValue) [(UIButton *)e.stack.arrangedSubviews[3 + x.intValue] sendActionsForControlEvents:UIControlEventTouchUpInside]; }
    if ([v isEqual:@"web"]) { Entry *e = c.table.visibleCells.lastObject; for (Entry *k in c.table.visibleCells) if ([k.text.text containsString:@"http"]) e = k; [e textView:e.text shouldInteractWithURL:[NSURL URLWithString:x] inRange:NSMakeRange(0, 0) interaction:UITextItemInteractionInvokeDefaultAction]; }
    if ([v isEqual:@"open"]) [l open:x tries:0];
    if ([v isEqual:@"fold"]) { NSArray *g = c.session[@"log"]; int k = x.intValue; for (NSUInteger i = 0; i < g.count; i++) if (g[i][@"fold"] && k-- == 0) { NSIndexPath *p = [NSIndexPath indexPathForRow:i inSection:0]; [c.table scrollToRowAtIndexPath:p atScrollPosition:UITableViewScrollPositionTop animated:NO]; [c.table layoutIfNeeded]; Entry *e = (id)[c.table cellForRowAtIndexPath:p]; if (e.toggle) e.toggle(); [c.table scrollToRowAtIndexPath:p atScrollPosition:UITableViewScrollPositionTop animated:NO]; } }
    if ([v isEqual:@"files"]) [c files];
    if ([v isEqual:@"settings"]) [l settings];
    if ([v isEqual:@"page"]) ShowPage(c, x, [c isKindOfClass:Chat.class] ? c.sid : nil);
    if ([v isEqual:@"type"]) { [c.input becomeFirstResponder]; c.input.text = x; c.input.selectedRange = NSMakeRange(x.length, 0); [c textViewDidChange:c.input]; }
    if ([v isEqual:@"complete"]) [c complete:x];
    if ([v isEqual:@"attachfile"]) [c attachFile:[NSURL fileURLWithPath:x]];
    if ([v isEqual:@"choosefiles"]) [c chooseFiles];
    if ([v isEqual:@"mic"]) [c dictate];
    if ([v isEqual:@"goback"]) for (NSDictionary *m in c.session[@"log"]) if (m[@"id"]) { [c back:m]; break; }
    if ([v isEqual:@"save"]) { Viewer *g = (Viewer *)((UINavigationController *)n.presentedViewController).topViewController; ((UITextView *)[g valueForKey:@"_edit"]).text = x; [g save]; }
    if ([v isEqual:@"sendnotes"]) [(Changes *)((UINavigationController *)c.presentedViewController).topViewController send];
    if ([v isEqual:@"sheet"]) { UIViewController *t = n; while (t.presentedViewController) t = t.presentedViewController; if ([t isKindOfClass:UIAlertController.class]) { UIAlertAction *w = nil; for (UIAlertAction *k in ((UIAlertController *)t).actions) if ([k.title isEqual:x]) w = k; void (^h)(UIAlertAction *) = [w valueForKey:@"handler"]; [t dismissViewControllerAnimated:NO completion:^{ if (h) h(w); }]; } }
    if ([v isEqual:@"plugins"]) {
        NSMutableString *o = [NSMutableString new]; dlopen("/System/Library/PrivateFrameworks/ChronoServices.framework/ChronoServices", RTLD_LAZY);
        for (NSString *b in @[@"com.cloudcodeipx.app.share", @"com.cloudcodeipx.app.widget"]) { NSError *e = nil; id x = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(NSClassFromString(@"NSExtension"), NSSelectorFromString(@"extensionWithIdentifier:error:"), b, &e); [o appendFormat:@"%@: %@ %@\n", b, x, e]; }
        id p = [NSClassFromString(@"CHSWidgetExtensionProvider") new]; [o appendFormat:@"provider %@\n", p]; @try { for (id x in [p valueForKey:@"extensions"]) if ([[x description] containsString:@"cloudcode"]) [o appendFormat:@"widget: %@\n", x]; } @catch (id e) { [o appendFormat:@"%@", e]; }
        [o writeToFile:[HC_DATA stringByAppendingString:@"/plugins.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    if ([v hasPrefix:@"sharein"]) {
        dlopen("/System/Library/Frameworks/Social.framework/Social", RTLD_LAZY); NSString *x2 = x; NSError *e = nil; id x = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(NSClassFromString(@"NSExtension"), NSSelectorFromString(@"extensionWithIdentifier:error:"), ([q hasPrefix:@"shareinR"] ? @"com.apple.reminders.sharingextension" : @"com.cloudcodeipx.app.share"), &e); static id keep; keep = x; (void)keep; NSExtensionItem *i = [NSExtensionItem new]; NSMutableArray *k = [NSMutableArray new];
        for (NSString *w in [x2 componentsSeparatedByString:@"|"]) [k addObject:[w hasPrefix:@"/"] ? [[NSItemProvider alloc] initWithItem:[NSURL fileURLWithPath:w] typeIdentifier:@"public.file-url"] : [w hasPrefix:@"http"] ? [[NSItemProvider alloc] initWithItem:[NSURL URLWithString:w] typeIdentifier:@"public.url"] : [[NSItemProvider alloc] initWithItem:w typeIdentifier:@"public.plain-text"]]; i.attachments = k;
        ((void (*)(id, SEL, id, id))objc_msgSend)(x, NSSelectorFromString(@"instantiateViewControllerWithInputItems:connectionHandler:"), @[i], ^(id r, NSError *g, UIViewController *u) { [[NSString stringWithFormat:@"%@ %@ %@", r, g, u] writeToFile:[HC_DATA stringByAppendingString:@"/plugins.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; if (u) dispatch_async(dispatch_get_main_queue(), ^{ [n presentViewController:u animated:YES completion:nil]; }); });
    }
    if ([v isEqual:@"shareout"]) Share(n, @[x]);
    if ([v isEqual:@"find"]) { l.navigationItem.searchController.active = YES; l.navigationItem.searchController.searchBar.text = x; }
    if ([v isEqual:@"hit"]) [l tableView:l.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:x.intValue inSection:0]];
    if ([v isEqual:@"note"]) { Changes *g = (id)((UINavigationController *)c.presentedViewController).topViewController; [g note:x at:[NSIndexPath indexPathForRow:0 inSection:0]]; }
    if ([v isEqual:@"row"]) { Page *g = (id)((UINavigationController *)n.presentedViewController).topViewController; for (NSInteger i = 0; i < [g numberOfSectionsInTableView:g.tableView]; i++) for (NSInteger j = 0; j < [g tableView:g.tableView numberOfRowsInSection:i]; j++) { NSIndexPath *q = [NSIndexPath indexPathForRow:j inSection:i]; Row *r = [g row:q]; if ([r.title isEqual:x]) { if (r.isSwitch) { r.act(!r.on); [g again]; } else [g tableView:g.tableView didSelectRowAtIndexPath:q]; i = 99; break; } } }
    if ([v isEqual:@"end"]) { UITableView *g = [(Page *)((UINavigationController *)n.presentedViewController).topViewController tableView]; [g setContentOffset:CGPointMake(0, g.contentSize.height - g.bounds.size.height + 40)]; }
    if ([v isEqual:@"tap"]) { Files *f = (id)((UINavigationController *)c.presentedViewController).topViewController; for (NSInteger i = 0; i < [f.tableView numberOfRowsInSection:0]; i++) if ([[f full:[NSIndexPath indexPathForRow:i inSection:0]].lastPathComponent isEqual:x]) [f tableView:f.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]]; }
    if ([v isEqual:@"erase"]) [(Files *)((UINavigationController *)c.presentedViewController).topViewController erase:@[x]];
    if ([v isEqual:@"attach"]) [c attach:[UIImage imageWithContentsOfFile:x]];
    if ([v isEqual:@"camera"]) [c camera];
    if ([v isEqual:@"shoot"]) { UIImagePickerController *k = (UIImagePickerController *)c.presentedViewController; if ([k isKindOfClass:UIImagePickerController.class]) [k takePicture]; }
    if ([v isEqual:@"use"]) { NSMutableArray *q2 = [NSMutableArray arrayWithObject:c.presentedViewController.view ?: n.view]; NSMutableString *o = [NSMutableString new]; while (q2.count) { UIView *w = q2[0]; [q2 removeObjectAtIndex:0]; if ([w isKindOfClass:UIButton.class] && !w.hidden) { NSString *t = ((UIButton *)w).currentTitle ?: w.accessibilityLabel; [o appendFormat:@"%@|", t]; if ([t isEqual:x]) { [(UIButton *)w sendActionsForControlEvents:UIControlEventTouchUpInside]; break; } } [q2 addObjectsFromArray:w.subviews]; } [o writeToFile:[HC_DATA stringByAppendingString:@"/plugins.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
    if ([v isEqual:@"choose"]) [c choose];
    if ([v isEqual:@"rename"]) Do(l, @{@"s": [Core.it.sessions.lastObject objectForKey:@"id"], @"name": x});
    if ([v isEqual:@"first"]) [l tableView:l.tableView moveRowAtIndexPath:[NSIndexPath indexPathForRow:Core.it.sessions.count - 1 inSection:0] toIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    if ([v isEqual:@"back"]) [n popToRootViewControllerAnimated:NO];
    if ([v isEqual:@"remove"]) [Core.it post:@{@"s": c.sid, @"do": @"remove"} done:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIImage *i = [[[UIGraphicsImageRenderer alloc] initWithBounds:self.window.bounds] imageWithActions:^(UIGraphicsImageRendererContext *k) { for (UIWindow *w in UIApplication.sharedApplication.windows) if (!w.hidden) [w.layer renderInContext:k.CGContext]; }];
        [UIImageJPEGRepresentation(i, .7) writeToFile:[HC_DATA stringByAppendingString:@"/snap.jpg"] atomically:YES]; });
}
#endif
@end
// "CloudCode --attention {json}": started by the core, so it also works when the app is closed.
@interface UNUserNotificationCenter (Private)
- (instancetype)initWithBundleIdentifier:(NSString *)b;
@end
// The widget shows the sessions' states; this asks iOS to draw it again.
@interface CHSTimelineController : NSObject
- (instancetype)initWithExtensionBundleIdentifier:(NSString *)b kind:(NSString *)k;
- (id)reloadTimeline;
@end
static void RedrawWidget(void) { dlopen("/System/Library/PrivateFrameworks/ChronoServices.framework/ChronoServices", RTLD_LAZY); { CHSTimelineController *c = [[NSClassFromString(@"CHSTimelineController") alloc] initWithExtensionBundleIdentifier:@"com.cloudcodeipx.app.widget" kind:@"sessions"]; if ([c respondsToSelector:@selector(reloadTimeline)]) [c reloadTimeline]; } }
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
int main(int c, char **v) { @autoreleasepool { if (c == 2 && !strcmp(v[1], "--redraw")) { RedrawWidget(); [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]]; return 0; } if (c == 3 && !strcmp(v[1], "--attention")) return Attention(@(v[2])); return UIApplicationMain(c, v, nil, @"HCApp"); } }
