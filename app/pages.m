// Included by main.m: usage, connectors, skills, memory, all changes, dictation.
static NSString *NameOf(NSArray<NSArray *> *pairs, id v);
static NSDictionary *TypeOf(NSString *name) { for (NSDictionary *t in Core.it.types) if ([t[@"name"] isEqual:name]) return t; return nil; }
static NSString *TypeWith(NSString *key, NSString *what) { for (NSDictionary *t in Core.it.types) if ([t[key] containsObject:what]) return t[@"name"]; return nil; }
static void Sheet(UIViewController *v, UIViewController *page) {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:page]; __weak UIViewController *w = page; page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:@"Done" image:nil identifier:nil handler:^(UIAction *a) { [w dismissViewControllerAnimated:YES completion:nil]; }]];
    [v presentViewController:n animated:YES completion:nil];
}
static void Share(UIViewController *v, NSArray *items) { UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil]; a.popoverPresentationController.sourceView = v.view; [v presentViewController:a animated:YES completion:nil]; }
static void Ask(UIViewController *v, NSString *title, NSString *text, NSArray<NSArray *> *fields, NSString *ok, void (^done)(NSArray<NSString *> *)) {     // fields: @[placeholder, value, secret?]
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert]; __weak UIAlertController *w = a;
    for (NSArray *f in fields) [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.placeholder = f[0]; t.text = f[1]; t.secureTextEntry = f.count > 2; t.autocorrectionType = UITextAutocorrectionTypeNo; t.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:ok style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { done([w.textFields valueForKey:@"text"] ?: @[]); }]]; [v presentViewController:a animated:YES completion:nil];
}
static NSArray *Note(NSString *t) { return @[@[@"", t, @[]]]; }

static NSString *When(double t) {           // 20:40 today, otherwise Wed 12:00
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:t]; NSDateFormatter *f = [NSDateFormatter new]; [f setLocalizedDateFormatFromTemplate:[NSCalendar.currentCalendar isDateInToday:d] ? @"jmm" : @"EEEjmm"]; return [f stringFromDate:d];
}
static UIViewController *UsagePage(NSString *sid) {
    NSString *type = TypeWith(@"calls", @"limits"); __block NSArray *parts = nil; __block NSDictionary *limits = nil; __block NSString *bad = nil; __block BOOL busy = NO;
    Page *p = NewPage(@"Usage", ^(Page *x) {
        NSMutableArray *o = [NSMutableArray new], *rows = [NSMutableArray new]; double now = NSDate.date.timeIntervalSince1970;
        for (NSDictionary *l in limits[@"rows"]) { double t = [l[@"resets"] doubleValue]; BOOL old = t && t < now; Row *r = R([l[@"id"] isEqual:@"5h"] ? l[@"name"] : [@"Weekly: " stringByAppendingString:l[@"name"]], nil, @"gauge", nil); r.sub = old ? @"Was reset since the last reply" : [NSString stringWithFormat:@"%.0f%% used · resets %@", [l[@"used"] doubleValue] * 100, When(t)]; [rows addObject:r]; }
        if (type) [o addObject:@[@"Plan limits", busy ? @"Asking…" : bad ?: rows.count ? [NSString stringWithFormat:@"As of %@. These numbers come with each reply on this phone. What you use elsewhere shows after the next reply, or tap the arrow; that sends one very small question.", When([limits[@"at"] doubleValue])] : @"Known after the first reply, or tap the arrow. That sends one very small question.", rows]];
        for (NSArray *s in parts) { NSMutableArray *rows = [NSMutableArray new]; for (NSArray *r in s[2]) [rows addObject:R(r[0], r[1], nil, nil)]; [o addObject:@[s[0], s[1], rows]]; } return (NSArray *)o;
    });
    __weak Page *w = p; void (^get)(NSString *) = ^(NSString *call) { if (!type) return; busy = [call isEqual:@"refresh"]; bad = nil; [w again]; w.navigationItem.rightBarButtonItem.enabled = !busy; [Core.it post:@{@"type": type, @"call": call} done:^(NSDictionary *j, NSString *e) { busy = NO; bad = e; if (!e) limits = j[@"answer"]; w.navigationItem.rightBarButtonItem.enabled = YES; [w again]; }]; };
    get(@"limits"); if (sid) [Core.it post:@{@"s": sid, @"call": @"usage"} done:^(NSDictionary *j, NSString *e) { parts = e ? Note(e) : j[@"answer"]; [w again]; }];
    if (type) { p.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a) { get(@"refresh"); }]]; p.navigationItem.rightBarButtonItem.accessibilityLabel = @"Refresh"; }
    return p;
}

// Connectors (MCP servers). With a session: also whether each one works there.
static UIViewController *ConnectorsPage(NSString *sid) {
    NSString *type = TypeWith(@"calls", @"connectors"); __block NSArray *all = nil, *live = nil; __block NSString *bad = nil; __block BOOL busy = NO; __block void (^load)(void); __block __weak Page *w;
    Page *p = NewPage(@"Connectors", ^(Page *x) {
        NSMutableArray *o = [NSMutableArray new], *rows = [NSMutableArray new];
        for (NSDictionary *c in all) { NSString *n = c[@"name"]; Row *r = R(n, nil, @"link", nil); r.sub = c[@"target"]; r.del = ^{ busy = YES; [w again]; [Core.it post:@{@"type": type, @"call": @"remove", @"args": @{@"name": n}} done:^(id j, NSString *e) { busy = NO; if (e) Alert(w, @"Not removed", e); load(); }]; }; [rows addObject:r]; }
        [o addObject:@[@"", busy ? @"Working…" : bad ?: !all ? @"Loading…" : all.count ? @"Swipe to remove. Used by sessions started or reopened after a change." : @"Connectors (MCP servers) give Claude extra tools, such as your notes or an online service. Tap + to add one. Only add connectors you trust: they can see what Claude sends them, and a command runs on this phone.", rows]];
        if (live.count) {
            NSMutableArray *k = [NSMutableArray new];
            for (NSDictionary *c in live) {
                NSString *n = c[@"name"], *st = c[@"state"]; BOOL auth = [st isEqual:@"needs-auth"]; Row *r = R(n, [st isEqual:@"connected"] ? [NSString stringWithFormat:@"%@ tools", c[@"tools"]] : auth ? @"Sign in" : st, [st isEqual:@"connected"] ? @"checkmark.circle" : @"exclamationmark.circle", auth ? ^(BOOL on) {
                    [Core.it post:@{@"s": sid, @"call": @"connect", @"args": @{@"name": n}} done:^(NSDictionary *j, NSString *e) { NSURL *u = [NSURL URLWithString:j[@"answer"][@"url"] ?: @""]; if (e || ![u.scheme hasPrefix:@"http"]) return Alert(w, @"Not signed in", e ?: @"This connector gave no sign-in page."); [w presentViewController:[[SFSafariViewController alloc] initWithURL:u] animated:YES completion:nil]; }]; } : nil);
                r.sub = [c[@"error"] length] ? c[@"error"] : nil; [k addObject:r];
            }
            [o addObject:@[@"In this session", @"", k]];
        }
        return (NSArray *)o;
    });
    w = p; __weak Page *me = p;
    load = ^{ if (!type) { bad = @"No session type here uses connectors."; return; } [Core.it post:@{@"type": type, @"call": @"connectors"} done:^(NSDictionary *j, NSString *e) { bad = e; all = j[@"answer"]; [me again]; }]; if (sid) [Core.it post:@{@"s": sid, @"call": @"connectors"} done:^(NSDictionary *j, NSString *e) { live = j[@"answer"]; [me again]; }]; };
    load(); void (^reload)(void) = load;
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:nil action:nil]; add.enabled = type != nil;
    add.primaryAction = [UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:@"plus"] identifier:nil handler:^(UIAction *a) {
        Ask(me, @"Add connector", @"Enter a web address (https://…) or a command that runs on this phone.", @[@[@"Name", @""], @[@"Address or command", @""], @[@"Access key (optional)", @"", @YES]], @"Add", ^(NSArray<NSString *> *v) {
            busy = YES; [me again]; [Core.it post:@{@"type": type, @"call": @"add", @"args": @{@"name": v[0], @"target": v[1], @"key": v[2]}} done:^(id j, NSString *e) { busy = NO; if (e) Alert(me, @"Not added", e); reload(); }]; });
    }]; add.accessibilityLabel = @"Add connector"; p.navigationItem.rightBarButtonItem = add;
    return p;
}

// Skills: one folder each, with a SKILL.md that says what it is for and how to do it.
@interface Importer : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^got)(NSURL *);
@end
@implementation Importer
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)u { for (NSURL *x in u) self.got(x); }
@end
static NSString *Front(NSString *md, NSString *key) {         // a value from the block between --- lines at the top
    NSRegularExpression *x = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\\A---\\r?\\n(?:.*\\n)*?%@:[ \\t]*(.+)", key] options:0 error:nil]; NSTextCheckingResult *m = [x firstMatchInString:md options:0 range:NSMakeRange(0, MIN(md.length, 6000))];
    return m ? [[md substringWithRange:[m rangeAtIndex:1]] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \"'\r"]] : nil;
}
static NSString *SkillName(NSString *t) { NSString *n = [[t.lowercaseString stringByReplacingOccurrencesOfString:@"[^a-z0-9]+" withString:@"-" options:NSRegularExpressionSearch range:NSMakeRange(0, t.length)] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-"]]; return n.length > 60 ? [n substringToIndex:60] : n; }
@interface Finder : NSObject <UISearchResultsUpdating>      // a search field above a page
@property (nonatomic, weak) Page *page; @property (nonatomic) NSString *text;
@end
@implementation Finder
- (void)updateSearchResultsForSearchController:(UISearchController *)c { NSString *t = [c.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; if ([t isEqual:self.text]) return; self.text = t; [self.page again]; }
- (BOOL)fits:(NSString *)t { for (NSString *w in [self.text componentsSeparatedByString:@" "]) if (w.length && ![t localizedStandardContainsString:w]) return NO; return YES; }       // every word, in any order
@end
static UIViewController *SkillsPage(NSString *sid) {           // of one session, or without one: those for all sessions
    NSString *type = TypeWith(@"places", @"skills"); if (sid && ![[Core.it find:sid][@"type"] isEqual:type]) type = nil; NSDictionary *who = sid ? @{@"s": sid} : @{}; NSDictionary *at = @{@"t": type ?: @"", @"place": @"skills"}, *off = @{@"t": type ?: @"", @"place": @"skills-off"}; __block NSArray *all = nil; __block NSString *bad = nil;
    Page *p = NewPage(@"Skills", nil); __weak Page *w = p; __block void (^load)(void);
    Finder *finder = [Finder new]; finder.page = p; finder.text = @""; UISearchController *find = [[UISearchController alloc] initWithSearchResultsController:nil]; find.searchResultsUpdater = finder; find.obscuresBackgroundDuringPresentation = NO; find.searchBar.placeholder = @"Search skills"; p.navigationItem.searchController = find; p.navigationItem.hidesSearchBarWhenScrolling = NO; p.definesPresentationContext = YES;
    void (^open)(NSString *, NSString *, BOOL) = ^(NSString *n, NSString *text, BOOL on) { Viewer *v = [Viewer new]; v.where = on ? at : off; v.path = [n stringByAppendingPathComponent:@"SKILL.md"]; v.fresh = text; v.title = n; [w.navigationController pushViewController:v animated:YES]; };
    p.build = ^(Page *x) {
        NSMutableArray *yes = [NSMutableArray new], *no = [NSMutableArray new], *common = [NSMutableArray new]; int onAll = 0, offAll = 0, commonAll = 0;
        for (NSDictionary *k in all) {
            NSString *n = k[@"name"]; BOOL on = [k[@"on"] boolValue], every = sid ? [k[@"all"] boolValue] : on; if (sid && every) commonAll++; else if (on) onAll++; else offAll++; if (![finder fits:[NSString stringWithFormat:@"%@ %@", n, k[@"about"]]]) continue;
            Row *r = sid && every ? R(n, nil, nil, nil) : S(n, nil, on, ^(BOOL want) { NSMutableDictionary *m = [who mutableCopy]; [m addEntriesFromDictionary:@{@"type": type, @"call": @"skill", @"args": @{@"name": n, @"on": @(want)}}]; [Core.it post:m done:^(NSDictionary *j, NSString *e) { if (e) Alert(w, @"Not changed", e); load(); }]; });
            r.sub = k[@"about"]; r.open = ^{ open(n, nil, every); }; if (!sid) r.del = ^{ [Core.it files:@"DELETE" where:on ? at : off path:n body:nil done:^(NSData *d, NSString *e) { if (e) Alert(w, @"Not deleted", e); load(); }]; }; [sid && every ? common : on ? yes : no addObject:r];
        }
        NSString *info = @"A skill teaches Claude how to do something. Claude uses it by itself when it fits, or type / and its name. Skills that are on here work in all sessions, once started or reopened.\n\nTo use a skill in one session only, leave it off here and turn it on in that session's menu, under Skills. You can also ask Claude to write a skill for you.";
        if (bad || !all) return @[@[@"", bad ?: @"Loading…", @[]]]; NSString *(^head)(NSString *, NSUInteger, int) = ^(NSString *t, NSUInteger shown, int n) { return finder.text.length ? [NSString stringWithFormat:@"%@ (%lu of %d)", t, (unsigned long)shown, n] : [NSString stringWithFormat:@"%@ (%d)", t, n]; };
        NSString *brief = @"Skills that are on here work in all sessions, once started or reopened. For one session only, use Skills in that session's menu.";
        if (sid) return @[@[head(@"On in this session", yes.count, onAll), finder.text.length ? @"" : @"Claude uses these when they fit, or type / and the name. A change works from your next message.", yes], @[common.count ? head(@"On in all sessions", common.count, commonAll) : @"", common.count && !finder.text.length ? @"Change these in Settings, Skills." : @"", common], @[head(@"Off", no.count, offAll), @"", no]];
        return offAll ? @[@[head(@"On", yes.count, onAll), finder.text.length ? @"" : brief, yes], @[head(@"Off", no.count, offAll), @"", no]] : @[@[finder.text.length ? head(@"On", yes.count, onAll) : @"", info, yes]];
    };
    load = ^{ NSMutableDictionary *m = [who mutableCopy]; [m addEntriesFromDictionary:@{@"type": type, @"call": @"skills"}]; [Core.it post:m done:^(NSDictionary *j, NSString *e) { bad = e; all = j[@"answer"]; [w again]; }]; };
    p.appear = ^{ (void)finder; load(); };
    static Importer *imp; imp = [Importer new]; imp.got = ^(NSURL *u) {
        NSString *t = [NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil], *n = SkillName(Front(t ?: @"", @"name") ?: u.lastPathComponent.stringByDeletingPathExtension); if (!t.length || !n.length) return Alert(w, @"Not added", @"Choose a SKILL.md text file.");
        [Core.it files:@"POST" where:at path:[n stringByAppendingPathComponent:@"SKILL.md"] body:[t dataUsingEncoding:NSUTF8StringEncoding] done:^(NSData *d, NSString *e) { if (e) Alert(w, @"Not added", [e containsString:@"EEXIST"] ? @"A skill with this name already exists." : e); load(); }]; };
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] menu:[UIMenu menuWithChildren:@[
        [UIAction actionWithTitle:@"New skill" image:[UIImage systemImageNamed:@"square.and.pencil"] identifier:nil handler:^(UIAction *a) { Ask(w, @"New skill", @"What is it called?", @[@[@"For example: weekly report", @""]], @"Next", ^(NSArray<NSString *> *v) { NSString *n = SkillName(v[0]); if (n.length) open(n, [NSString stringWithFormat:@"---\nname: %@\ndescription: What it does, and when Claude should use it.\n---\n\nWrite the steps here.\n", n], YES); }); }],
        [UIAction actionWithTitle:@"Import SKILL.md" image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil handler:^(UIAction *a) { UIDocumentPickerViewController *c = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeText, UTTypeData] asCopy:YES]; c.delegate = imp; [w presentViewController:c animated:YES completion:nil]; }]]]];
    add.accessibilityLabel = @"Add skill"; add.enabled = type != nil; if (!sid) p.navigationItem.rightBarButtonItem = add; if (!type) { all = @[]; bad = sid ? @"This session does not use skills." : @"No session type here uses skills."; p.appear = nil; }
    return p;
}
static UIViewController *MemoryPage(void) { Viewer *v = [Viewer new]; v.where = @{@"t": TypeWith(@"places", @"memory") ?: @"", @"place": @"memory"}; v.path = @"CLAUDE.md"; v.title = @"Memory"; v.fresh = @""; v.ghost = @"What Claude should always know, in every session. For example: Keep answers short."; return v; }

#pragma mark All changes of a session
@interface Changes : UITableViewController
@property (nonatomic) NSString *sid;
@end
@implementation Changes { NSMutableArray<NSArray *> *_parts; NSMutableDictionary<NSIndexPath *, NSString *> *_notes; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"All changes"; self.view.backgroundColor = BG; self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; _parts = [NSMutableArray new]; _notes = [NSMutableDictionary new]; NSMutableDictionary *by = [NSMutableDictionary new];
    for (NSDictionary *m in [Core.it find:self.sid][@"log"]) { NSDictionary *f = m[@"fold"]; if (![f[@"kind"] isEqual:@"diff"] || ![f[@"state"] isEqual:@"ok"]) continue; NSString *n = f[@"detail"]; NSMutableArray *l = by[n]; if (!l) { l = by[n] = [NSMutableArray new]; [_parts addObject:@[n, l]]; } [l addObjectsFromArray:[Clean(f[@"text"]) componentsSeparatedByString:@"\n"]]; }
    UILabel *l = [UILabel new]; l.text = @"No files were changed yet."; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.secondaryLabelColor; if (!_parts.count) self.tableView.backgroundView = l; else { l.text = @"Tap a line to comment on it"; l.font = [UIFont systemFontOfSize:13]; l.frame = CGRectMake(0, 0, 0, 32); self.tableView.tableHeaderView = l; } [self head];
}
- (void)head { __weak Changes *me = self; NSUInteger n = _notes.count; self.navigationItem.rightBarButtonItem = n ? [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:[NSString stringWithFormat:@"Send %lu", (unsigned long)n] image:nil identifier:nil handler:^(UIAction *a) { [me send]; }]] : nil; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _parts.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_parts[s][1] count]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { int a = 0, d = 0; for (NSString *l in _parts[s][1]) { a += [l hasPrefix:@"+"]; d += [l hasPrefix:@"-"]; } return [NSString stringWithFormat:@"%@   +%d −%d", _parts[s][0], a, d]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"d"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"d"]; NSString *l = _parts[i.section][1][i.row]; NSMutableAttributedString *a = [Diff(l.length ? l : @" ", Mono()) mutableCopy];
    if (_notes[i]) [a appendAttributedString:Plain([@"\n💬 " stringByAppendingString:_notes[i]], Body(), WARN)]; c.textLabel.numberOfLines = 0; c.textLabel.attributedText = a; c.backgroundColor = [l hasPrefix:@"+"] ? [GREEN colorWithAlphaComponent:.1] : [l hasPrefix:@"-"] ? [RED colorWithAlphaComponent:.1] : UIColor.clearColor; return c;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { NSMutableAttributedString *a = Plain(_parts[i.section][1][i.row], Mono(), UIColor.labelColor); CGFloat w = t.bounds.size.width - 40, h = [a boundingRectWithSize:CGSizeMake(w, 9999) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height; if (_notes[i]) h += [Plain([@"💬 " stringByAppendingString:_notes[i]], Body(), WARN) boundingRectWithSize:CGSizeMake(w, 9999) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height + 4; return MAX(h, 14) + 5; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { [t deselectRowAtIndexPath:i animated:YES]; __weak Changes *me = self; Ask(self, @"Comment on this line", _parts[i.section][1][i.row], @[@[@"Your comment", _notes[i] ?: @""]], @"Save", ^(NSArray<NSString *> *v) { [me note:v[0] at:i]; }); }
- (void)note:(NSString *)n at:(NSIndexPath *)i { _notes[i] = n.length ? n : nil; [self head]; [self.tableView reloadData]; }
- (void)send {
    NSMutableString *o = [@"My comments on your changes:" mutableCopy]; for (NSIndexPath *i in [_notes.allKeys sortedArrayUsingSelector:@selector(compare:)]) [o appendFormat:@"\n- %@, line `%@`: %@", _parts[i.section][0], _parts[i.section][1][i.row], _notes[i]];
    __weak Changes *me = self; [Core.it post:@{@"s": self.sid, @"in": o} done:^(id j, NSString *p) { if (p) Problem(me, p); else [me dismissViewControllerAnimated:YES completion:nil]; }];
}
@end

#pragma mark Dictation
@interface Dictation : NSObject
@property (nonatomic, copy) void (^heard)(NSString *); @property (nonatomic, copy) void (^ended)(NSString *problem); @property (nonatomic, readonly) BOOL on;
@end
@implementation Dictation { AVAudioEngine *_engine; SFSpeechAudioBufferRecognitionRequest *_ask; SFSpeechRecognitionTask *_task; }
- (void)start {
    __weak Dictation *me = self; [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus s) { [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL mic) { dispatch_async(dispatch_get_main_queue(), ^{ if (s != SFSpeechRecognizerAuthorizationStatusAuthorized || !mic) me.ended(@"Allow the microphone and speech recognition for Cloud Code in the phone's Settings."); else [me listen]; }); }]; }];
}
- (void)listen {
    NSString *l = [NSUserDefaults.standardUserDefaults stringForKey:@"speech"]; SFSpeechRecognizer *r = l.length ? [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:l]] : [SFSpeechRecognizer new] ?: [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
    if (!r.available) return self.ended(@"Speech recognition is not available for this language right now."); NSError *e = nil; AVAudioSession *a = AVAudioSession.sharedInstance;
    [a setCategory:AVAudioSessionCategoryRecord mode:AVAudioSessionModeMeasurement options:AVAudioSessionCategoryOptionDuckOthers error:&e]; [a setActive:YES withOptions:0 error:&e]; _engine = [AVAudioEngine new]; AVAudioFormat *f = [_engine.inputNode outputFormatForBus:0];
    if (e || f.sampleRate == 0) { _engine = nil; return self.ended(e.localizedDescription ?: @"The microphone is not available."); }
    _ask = [SFSpeechAudioBufferRecognitionRequest new]; _ask.shouldReportPartialResults = YES; if ([_ask respondsToSelector:NSSelectorFromString(@"setAddsPunctuation:")]) [_ask setValue:@YES forKey:@"addsPunctuation"]; if (r.supportsOnDeviceRecognition) _ask.requiresOnDeviceRecognition = YES; SFSpeechAudioBufferRecognitionRequest *ask = _ask; __weak Dictation *me = self;
    [_engine.inputNode installTapOnBus:0 bufferSize:1024 format:f block:^(AVAudioPCMBuffer *b, AVAudioTime *t) { [ask appendAudioPCMBuffer:b]; }]; [_engine prepare]; if (![_engine startAndReturnError:&e]) { [self stop]; return self.ended(e.localizedDescription); }
    _on = YES; _task = [r recognitionTaskWithRequest:_ask resultHandler:^(SFSpeechRecognitionResult *x, NSError *q) { dispatch_async(dispatch_get_main_queue(), ^{ Dictation *d = me; if (!d || d->_ask != ask) return; if (x) d.heard(x.bestTranscription.formattedString); if (q || x.isFinal) { [d stop]; d.ended(nil); } }); }];
}
- (void)stop { if (!_engine) return; [_engine stop]; [_engine.inputNode removeTapOnBus:0]; [_ask endAudio]; [_task cancel]; _engine = nil; _ask = nil; _task = nil; _on = NO; [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil]; }
@end
