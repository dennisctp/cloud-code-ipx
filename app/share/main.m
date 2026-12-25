// The "Cloud Code" entry in the share menu of other apps. It puts what was shared in data/inbox/<id>/ and opens the
// app, which asks which session it is for. Nothing is sent to a session from here.
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#define INBOX @"/var/jb/var/mobile/cloud-code-ipx/data/inbox"
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (BOOL)openURL:(NSURL *)u withOptions:(NSDictionary *)o;
@end

@interface ShareView : UIViewController
@end
@implementation ShareView { NSString *_dir; NSMutableArray<NSString *> *_text; NSString *_problem; int _n; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.view.backgroundColor = UIColor.systemBackgroundColor; UIActivityIndicatorView *w = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge]; [w startAnimating]; w.center = self.view.center; w.autoresizingMask = 45; [self.view addSubview:w];
    NSString *id = NSUUID.UUID.UUIDString, *part = [INBOX stringByAppendingFormat:@"/.%@", id]; _dir = part; _text = [NSMutableArray new]; NSError *e = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:part withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:&e]) _problem = e.localizedDescription;
    dispatch_group_t g = dispatch_group_create();
    for (NSExtensionItem *i in self.extensionContext.inputItems) { NSString *said = i.attributedContentText.string; if (said.length) [_text addObject:said]; for (NSItemProvider *p in i.attachments) [self take:p group:g]; }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ [self finish:id]; });
}
- (void)take:(NSItemProvider *)p group:(dispatch_group_t)g {
    BOOL file = [p hasItemConformingToTypeIdentifier:UTTypeFileURL.identifier]; NSString *url = UTTypeURL.identifier, *text = UTTypePlainText.identifier; dispatch_group_enter(g);
    void (^words)(id, NSError *) = ^(id v, NSError *e) { NSString *t = [v isKindOfClass:NSURL.class] ? [v absoluteString] : [v isKindOfClass:NSString.class] ? v : [v isKindOfClass:NSAttributedString.class] ? [v string] : nil; dispatch_async(dispatch_get_main_queue(), ^{ if (t && ![self->_text containsObject:t]) [self->_text addObject:t]; dispatch_group_leave(g); }); };
    if (!file && [p hasItemConformingToTypeIdentifier:url]) [p loadItemForTypeIdentifier:url options:nil completionHandler:^(id v, NSError *e) { words(v, e); }];
    else if (!file && [p hasItemConformingToTypeIdentifier:text] && !p.suggestedName) [p loadItemForTypeIdentifier:text options:nil completionHandler:^(id v, NSError *e) { words(v, e); }];
    else {
        NSString *type = nil; for (NSString *t in p.registeredTypeIdentifiers) if (![t isEqual:UTTypeFileURL.identifier] && [[UTType typeWithIdentifier:t] conformsToType:UTTypeData]) { type = t; break; }
        void (^other)(void) = ^{ [p loadFileRepresentationForTypeIdentifier:type ?: UTTypeData.identifier completionHandler:^(NSURL *u, NSError *e) {        // the file is gone after this block
            NSError *q = e; if (u) { @synchronized (self) { NSString *n = [p.suggestedName stringByReplacingOccurrencesOfString:@"/" withString:@"-"] ?: u.lastPathComponent; if (!n.pathExtension.length && u.pathExtension.length) n = [n stringByAppendingPathExtension:u.pathExtension];
            NSString *to = [NSString stringWithFormat:@"%@/%d", self->_dir, ++self->_n]; [NSFileManager.defaultManager createDirectoryAtPath:to withIntermediateDirectories:NO attributes:nil error:nil]; to = [to stringByAppendingPathComponent:n]; [NSFileManager.defaultManager copyItemAtPath:u.path toPath:to error:&q]; } } if (q) self->_problem = q.localizedDescription; dispatch_group_leave(g); }]; };
        if (!file) return other(); [p loadItemForTypeIdentifier:UTTypeFileURL.identifier options:nil completionHandler:^(id v, NSError *e) {        // the file itself, with its real name
            NSURL *u = [v isKindOfClass:NSURL.class] ? v : [v isKindOfClass:NSData.class] ? [NSURL URLWithDataRepresentation:v relativeToURL:nil] : nil; BOOL ok = NO, in = [u startAccessingSecurityScopedResource];
            if (u.isFileURL) @synchronized (self) { NSString *to = [NSString stringWithFormat:@"%@/%d", self->_dir, ++self->_n]; [NSFileManager.defaultManager createDirectoryAtPath:to withIntermediateDirectories:NO attributes:nil error:nil]; ok = [NSFileManager.defaultManager copyItemAtPath:u.path toPath:[to stringByAppendingPathComponent:u.lastPathComponent] error:nil]; }
            if (in) [u stopAccessingSecurityScopedResource]; if (ok) dispatch_group_leave(g); else other(); }];
    }
}
- (void)finish:(NSString *)id {
    if (_text.count) [[_text componentsJoinedByString:@"\n"] writeToFile:[_dir stringByAppendingString:@"/text"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSFileManager *f = NSFileManager.defaultManager; if (![f contentsOfDirectoryAtPath:_dir error:nil].count) { [f removeItemAtPath:_dir error:nil]; return [self say:_problem ?: @"Nothing here can be shared with Cloud Code."]; }
    [f moveItemAtPath:_dir toPath:[INBOX stringByAppendingPathComponent:id] error:nil];         // complete: the app may take it now
    BOOL ok = [[NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace] openURL:[NSURL URLWithString:@"cloudcode://share"] withOptions:nil]; if (ok) [self.extensionContext completeRequestReturningItems:@[] completionHandler:nil]; else [self say:@"Saved. Open Cloud Code to choose a session."];
}
- (void)say:(NSString *)t { UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Cloud Code" message:t preferredStyle:UIAlertControllerStyleAlert]; [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self.extensionContext completeRequestReturningItems:@[] completionHandler:nil]; }]]; [self presentViewController:a animated:YES completion:nil]; }
@end
