#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#include <zlib.h>

static NSString *LYDocs(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

static BOOL LYUnzip(NSString *path, NSString *dstDir, NSError **err) {
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:err];
    if (!d) return NO;
    const uint8_t *b = (const uint8_t *)d.bytes;
    NSUInteger n = d.length;
    if (n < 32) return NO;

    NSInteger eocd = -1;
    NSUInteger lim = n > 70000 ? n - 70000 : 0;
    for (NSInteger i = (NSInteger)n - 22; i >= (NSInteger)lim; i--) {
        if (b[i] == 0x50 && b[i+1] == 0x4b && b[i+2] == 0x05 && b[i+3] == 0x06) { eocd = i; break; }
    }
    if (eocd < 0) return NO;

    uint16_t count = 0; uint32_t cdoff = 0;
    memcpy(&count, b + eocd + 10, 2);
    memcpy(&cdoff, b + eocd + 16, 4);
    if (!count || cdoff >= n) return NO;

    NSFileManager *fm = [NSFileManager defaultManager];
    uint64_t p = cdoff;
    NSInteger okCount = 0;

    for (uint16_t i = 0; i < count; i++) {
        if (p + 46 > n) break;
        if (!(b[p] == 0x50 && b[p+1] == 0x4b && b[p+2] == 0x01 && b[p+3] == 0x02)) break;

        uint16_t method = 0, nlen = 0, elen = 0, clen = 0;
        uint32_t csize = 0, usize = 0, lho = 0;
        memcpy(&method, b + p + 10, 2);
        memcpy(&csize,  b + p + 20, 4);
        memcpy(&usize,  b + p + 24, 4);
        memcpy(&nlen,   b + p + 28, 2);
        memcpy(&elen,   b + p + 30, 2);
        memcpy(&clen,   b + p + 32, 2);
        memcpy(&lho,    b + p + 42, 4);

        if (p + 46 + nlen > n) break;
        NSString *name = [[NSString alloc] initWithBytes:b + p + 46 length:nlen encoding:NSUTF8StringEncoding];
        p += 46 + nlen + elen + clen;
        if (!name.length) continue;
        if ([name containsString:@".."] || [name hasPrefix:@"/"]) continue;
        if ([name hasPrefix:@"__MACOSX"]) continue;

        NSString *out = [dstDir stringByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }
        [fm createDirectoryAtPath:[out stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:nil];

        if (lho + 30 > n) continue;
        uint16_t lnlen = 0, lelen = 0;
        memcpy(&lnlen, b + lho + 26, 2);
        memcpy(&lelen, b + lho + 28, 2);
        uint64_t dataOff = (uint64_t)lho + 30 + lnlen + lelen;
        if (dataOff + csize > n) continue;

        if (method == 0) {
            NSData *chunk = [NSData dataWithBytesNoCopy:(void *)(b + dataOff) length:csize freeWhenDone:NO];
            if (![chunk writeToFile:out atomically:YES]) continue;
        } else if (method == 8) {
            NSMutableData *dst = [NSMutableData dataWithLength:usize ? usize : 1];
            z_stream zs; memset(&zs, 0, sizeof(zs));
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) continue;
            zs.next_in = (Bytef *)(b + dataOff);
            zs.avail_in = csize;
            zs.next_out = (Bytef *)dst.mutableBytes;
            zs.avail_out = (uInt)dst.length;
            int r = inflate(&zs, Z_FINISH);
            inflateEnd(&zs);
            if (r != Z_STREAM_END) continue;
            dst.length = zs.total_out;
            if (![dst writeToFile:out atomically:YES]) continue;
        } else {
            continue;
        }
        okCount++;
    }
    return okCount > 0;
}

@interface LYOverlay : UIViewController <UIDocumentPickerDelegate>
@property (nonatomic, strong) UIButton *orb;
@property (nonatomic, strong) UIVisualEffectView *blur;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, assign) BOOL panelOpen;
@end

static LYOverlay *gLY = nil;
static UIWindow *gLYWindow = nil;

@implementation LYOverlay

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    blur.layer.cornerRadius = 20;
    blur.layer.cornerCurve = kCACornerCurveContinuous;
    blur.clipsToBounds = YES;
    blur.layer.borderWidth = 1.0;
    blur.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor;
    blur.hidden = YES;
    [self.view addSubview:blur];
    self.blur = blur;

    UIView *panel = blur.contentView;
    panel.userInteractionEnabled = YES;

    UILabel *title = [[UILabel alloc] init];
    title.text = @"流云材质 · 悬浮窗";
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    title.textColor = [UIColor whiteColor];
    [panel addSubview:title];
    title.tag = 1001;

    UILabel *status = [[UILabel alloc] init];
    status.font = [UIFont systemFontOfSize:11.5];
    status.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    status.numberOfLines = 2;
    status.text = @"mcpack / zip 均可导入";
    [panel addSubview:status];
    self.status = status;
    status.tag = 1002;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    [close setTitleColor:[UIColor colorWithWhite:1 alpha:0.7] forState:UIControlStateNormal];
    [close addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:close];
    close.tag = 1003;

    [panel addSubview:[self mkButton:@"导入材质包  .mcpack / .zip" action:@selector(doImport) tag:2001]];
    [panel addSubview:[self mkButton:@"查看已装资源包" action:@selector(doList) tag:2002]];
    [panel addSubview:[self mkButton:@"杀en配置（复制到 Documents）" action:@selector(doConfig) tag:2003]];

    UIButton *orb = [UIButton buttonWithType:UIButtonTypeCustom];
    orb.frame = CGRectZero;
    orb.layer.cornerRadius = 27;
    orb.layer.cornerCurve = kCACornerCurveContinuous;
    orb.backgroundColor = [UIColor colorWithRed:0.10 green:0.72 blue:0.85 alpha:0.92];
    orb.layer.borderWidth = 1.0;
    orb.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    orb.layer.shadowColor = [UIColor blackColor].CGColor;
    orb.layer.shadowOpacity = 0.35;
    orb.layer.shadowRadius = 8;
    orb.layer.shadowOffset = CGSizeMake(0, 3);
    [orb setTitle:@"材" forState:UIControlStateNormal];
    [orb setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    orb.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    [orb addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:orb];
    self.orb = orb;

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
    [orb addGestureRecognizer:pan];
}

- (UIButton *)mkButton:(NSString *)title action:(SEL)sel tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = tag;
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    b.layer.cornerRadius = 12;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1.0;
    b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.10].CGColor;
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 12);
    b.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    CGFloat pw = MIN(330, b.size.width - 40);
    CGFloat ph = 250;
    self.blur.frame = CGRectMake((b.size.width - pw) / 2, (b.size.height - ph) / 2, pw, ph);
    UIView *p = self.blur.contentView;
    CGFloat w = pw;
    UILabel *title = [p viewWithTag:1001];
    title.frame = CGRectMake(18, 16, w - 60, 22);
    UIButton *close = (UIButton *)[p viewWithTag:1003];
    close.frame = CGRectMake(w - 46, 10, 36, 36);
    self.status.frame = CGRectMake(18, 40, w - 36, 30);
    NSArray *tags = @[@2001, @2002, @2003];
    CGFloat y = 78;
    for (NSNumber *t in tags) {
        UIView *v = [p viewWithTag:t.integerValue];
        v.frame = CGRectMake(16, y, w - 32, 46);
        y += 54;
    }
    if (CGPointEqualToPoint(self.orb.center, CGPointZero)) {
        NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
        CGFloat sx = [u doubleForKey:@"ly_orb_x"];
        CGFloat sy = [u doubleForKey:@"ly_orb_y"];
        if (sx > 0 && sy > 0) self.orb.center = CGPointMake(sx, sy);
        else self.orb.center = CGPointMake(b.size.width - 46, b.size.height * 0.32);
        self.orb.bounds = CGRectMake(0, 0, 54, 54);
    }
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.view];
    CGPoint c = self.orb.center;
    CGFloat r = 27;
    c.x = MIN(MAX(c.x + t.x, r + 6), self.view.bounds.size.width - r - 6);
    c.y = MIN(MAX(c.y + t.y, r + 6), self.view.bounds.size.height - r - 6);
    self.orb.center = c;
    [g setTranslation:CGPointZero inView:self.view];
    if (g.state == UIGestureRecognizerStateEnded) {
        [[NSUserDefaults standardUserDefaults] setDouble:c.x forKey:@"ly_orb_x"];
        [[NSUserDefaults standardUserDefaults] setDouble:c.y forKey:@"ly_orb_y"];
    }
}

- (void)togglePanel {
    self.panelOpen = !self.panelOpen;
    self.blur.hidden = !self.panelOpen;
    if (self.panelOpen) [self.view bringSubviewToFront:self.orb];
}

- (NSString *)packsDir {
    return [LYDocs() stringByAppendingPathComponent:@"games/com.mojang/resource_packs"];
}

- (void)doImport {
    NSArray *types = @[@"com.pkware.zip-archive", @"public.zip-archive", @"public.item", @"public.data"];
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:types inMode:UIDocumentPickerModeImport];
    p.delegate = self;
    p.allowsMultipleSelection = NO;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (!u) return;
    BOOL sec = [u startAccessingSecurityScopedResource];
    NSString *name = u.lastPathComponent;
    if (!name.length) name = @"pack.mcpack";
    NSString *base = [name stringByDeletingPathExtension];
    NSString *dst = [self.packsDir stringByAppendingPathComponent:base];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *impDir = [LYDocs() stringByAppendingPathComponent:@"liuyun_imports"];
    [fm createDirectoryAtPath:impDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *keep = [impDir stringByAppendingPathComponent:name];
    [fm removeItemAtPath:keep error:nil];
    [fm copyItemAtPath:u.path toPath:keep error:nil];

    NSError *err = nil;
    BOOL ok = LYUnzip(keep, dst, &err);
    if (sec) [u stopAccessingSecurityScopedResource];

    NSString *msg;
    if (ok) {
        msg = [NSString stringWithFormat:@"已解压到\n%@\n进游戏 设置-资源包 启用后重启生效。", dst];
    } else {
        msg = [NSString stringWithFormat:@"解压失败：%@\n文件已留在 %@", err.localizedDescription ?: @"压缩包结构不认识", keep];
    }
    self.status.text = ok ? @"导入完成，等待启用" : @"导入失败";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"材质包导入" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c {
    self.status.text = @"已取消";
}

- (void)doList {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:self.packsDir error:nil];
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *n in items) {
        if ([n hasPrefix:@"."]) continue;
        [names addObject:n];
        if (names.count >= 40) break;
    }
    NSString *txt = names.count ? [names componentsJoinedByString:@"\n"] : @"目录是空的";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"资源包目录（%lu）", (unsigned long)names.count]
                                                              message:txt preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)doConfig {
    NSString *src = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"data/liuyun/en_config.json"];
    NSData *d = [NSData dataWithContentsOfFile:src];
    if (!d) {
        self.status.text = @"包里没有找到 en_config.json";
        return;
    }
    NSString *dst = [LYDocs() stringByAppendingPathComponent:@"en_config.json"];
    [d writeToFile:dst atomically:YES];
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    NSInteger rules = 0;
    for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([t hasPrefix:@"\""]) rules++;
    }
    self.status.text = [NSString stringWithFormat:@"配置已复制（%ld 行）", (long)rules];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"杀en 配置"
                                                              message:[NSString stringWithFormat:@"已复制到\n%@", dst]
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

static void LYShow(void) {
    if (gLYWindow) return;
    UIWindowScene *sc = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) {
            if (s.activationState == UISceneActivationStateForegroundActive) { sc = (UIWindowScene *)s; break; }
        }
    }
    if (!sc) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]]) { sc = (UIWindowScene *)s; break; }
        }
    }
    if (!sc) return;
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:sc];
    w.windowLevel = UIWindowLevelAlert - 1;
    w.backgroundColor = [UIColor clearColor];
    LYOverlay *vc = [[LYOverlay alloc] init];
    w.rootViewController = vc;
    w.hidden = NO;
    gLYWindow = w;
    gLY = vc;
}

static void LYSchedule(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LYShow();
    });
}

%ctor {
    @autoreleasepool {
        LYSchedule();
    }
}
