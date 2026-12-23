// InfuseRotate
// 1) 재생 화면 상단에 가로/세로 전환 버튼을 추가한다.
//    iOS 기기의 "세로 화면 방향 잠금"이 켜져 있어도 requestGeometryUpdate 로 강제 회전한다.
// 2) 재생바(OBSlider)를 탭하면 그 위치로 바로 이동한다.
// 3) 파일(폴더) 탐색 중 영상을 탭하면 상세(개요) 화면 없이 바로 재생한다.
// 4) 아이폰에서 플레이어 밖(목록 화면)은 세로로 유지한다.
// 5) Safari 유저스크립트가 넘긴 Referer/User-Agent/쿠키를 해당 영상 요청에 붙인다 (403 대응).
//    진단 로그: 파일 앱 › 나의 iPhone › Infuse › InfuseRotate-log.txt (연동 관련 요청만 기록)
// 6) 조작 화면이 숨겨진 상태에서 스와이프로 탐색하면 조작 화면 대신 시간 + 얇은 진행 선만 표시한다.
// 7) 재생 화면 상단에 다운로드 버튼을 추가한다 (Infuse 자체 다운로드 기능 호출).

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// 0 = 강제하지 않음(앱 기본 동작), 그 외 = 강제할 방향 마스크
static UIInterfaceOrientationMask gForcedMask = 0;
static const NSInteger kRotateButtonTag = 0x524F5441; // 'ROTA'
static const NSInteger kDownloadButtonTag = 0x444F574E; // 'DOWN'
static const NSInteger kSeekOverlayTag = 0x5345454B;    // 'SEEK'

static void IRLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

// 플레이어 VC 는 Swift 클래스라 런타임 이름이 맹글링되어 있다.
static const char *kVideoVCClassName = "_TtC6infuse21FCVideoViewController";

@interface FCVideoViewController : UIViewController
@end

@interface FCVideoControlPanelBaseView : UIView
- (BOOL)controlsAreHidden;
- (id)commonModel;
- (double)playbackDuration;
@end

@interface FCVideoControlPanelView : FCVideoControlPanelBaseView
@end

@interface IRCommonModel : NSObject
- (double)currentTime;
@end

@interface FCFileDownloadActionsPerformer : NSObject
+ (instancetype)shared;
- (void)setItem:(id)item;
- (void)performDownloadAction:(NSInteger)action forItem:(id)item;
@end

@interface OBSlider : UISlider
@property (nonatomic) BOOL allowTrackFromAnyPoint;
@end

@interface FCPlaybackAssistant : NSObject
- (void)playItem:(id)item;
- (void)playItem:(id)item fromRepository:(id)repository select:(NSInteger)select;
@end

@interface FCItemsViewController : UIViewController
- (FCPlaybackAssistant *)playbackAssistant;
- (id)mediaItemsRepositoryForRepoID:(id)repoID;
- (id)folderItem;
- (id)remoteFolder;
@end

@interface FCItemsViewController_iOS : FCItemsViewController
- (NSUInteger)interfaceType;
@end

#pragma mark - Helpers

static UIViewController *IRFindVideoController(UIResponder *responder) {
    Class cls = objc_getClass(kVideoVCClassName);
    while (responder) {
        if (cls && [responder isKindOfClass:cls]) return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

static UIWindowScene *IRSceneForView(UIView *view) {
    UIWindowScene *scene = view.window.windowScene;
    if (scene) return scene;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)s;
    }
    return nil;
}

static BOOL IRIsLandscape(UIView *view) {
    UIWindowScene *scene = IRSceneForView(view);
    return UIInterfaceOrientationIsLandscape(scene.interfaceOrientation);
}

static void IRUpdateButtonImage(UIButton *button) {
    // 현재 가로면 "세로로" 아이콘, 세로면 "가로로" 아이콘
    NSString *name = IRIsLandscape(button) ? @"iphone" : @"iphone.landscape";
    if ([button.accessibilityIdentifier isEqualToString:name]) return; // 바뀔 때만 갱신 (레이아웃 루프 방지)
    button.accessibilityIdentifier = name;
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    UIImage *img = [[UIImage systemImageNamed:name withConfiguration:cfg]
                    imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    [button setImage:img forState:UIControlStateNormal];
}

static void IRSetNeedsOrientationUpdate(UIViewController *vc) {
    // 회전 판단에 관여하는 VC 체인 모두에 갱신 요청
    UIViewController *c = vc;
    while (c) {
        [c setNeedsUpdateOfSupportedInterfaceOrientations];
        c = c.parentViewController ?: c.presentingViewController;
        if (c == vc) break;
    }
    UIViewController *root = vc.view.window.rootViewController;
    [root setNeedsUpdateOfSupportedInterfaceOrientations];
}

static void IRRotate(UIButton *button) {
    UIViewController *vc = IRFindVideoController(button);
    UIWindowScene *scene = IRSceneForView(button);
    if (!scene) return;

    BOOL toLandscape = !IRIsLandscape(button);
    UIInterfaceOrientationMask mask = toLandscape ? UIInterfaceOrientationMaskLandscapeRight
                                                  : UIInterfaceOrientationMaskPortrait;
    gForcedMask = mask;
    if (vc) IRSetNeedsOrientationUpdate(vc);

    UIWindowSceneGeometryPreferencesIOS *prefs =
        [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask];
    [scene requestGeometryUpdateWithPreferences:prefs errorHandler:^(NSError *error) {
        NSLog(@"[InfuseRotate] geometry update failed: %@", error);
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        IRUpdateButtonImage(button);
    });
}

#pragma mark - Button target

@interface IRRotateTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(UIButton *)sender;
@end

@implementation IRRotateTarget
+ (instancetype)shared {
    static IRRotateTarget *t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ t = [IRRotateTarget new]; });
    return t;
}
- (void)tapped:(UIButton *)sender {
    IRRotate(sender);
}
@end

#pragma mark - 다운로드 버튼

// 재생 중인 항목을 Infuse 가 쓰는 VFSItem 으로 꺼낸다 (감싼 객체면 흔한 접근자로 한 단계 풀어본다)
static id IRExtractVFSItem(id obj) {
    Class vfs = objc_getClass("VFSItem");
    if (!obj || !vfs) return nil;
    if ([obj isKindOfClass:vfs]) return obj;
    for (NSString *name in @[@"vfsItem", @"item", @"mediaItem", @"playingItem", @"file", @"videoItem"]) {
        SEL sel = NSSelectorFromString(name);
        if (![obj respondsToSelector:sel]) continue;
        id r = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
        if ([r isKindOfClass:vfs]) return r;
    }
    return nil;
}

static id IRGetIvar(id obj, const char *name);

static void IRSetDownloadIcon(UIButton *button, NSString *name) {
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    UIImage *img = [[UIImage systemImageNamed:name withConfiguration:cfg]
                    imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    [button setImage:img forState:UIControlStateNormal];
}

static void IRDownloadCurrent(UIButton *button) {
    UIViewController *vc = IRFindVideoController(button);
    id mc = vc ? IRGetIvar(vc, "modelContainer") : nil;
    id raw = nil, item = nil;
    if ([mc respondsToSelector:NSSelectorFromString(@"playingOrLastPlayedItem")]) {
        raw = ((id (*)(id, SEL))objc_msgSend)(mc, NSSelectorFromString(@"playingOrLastPlayedItem"));
        item = IRExtractVFSItem(raw);
    }
    if (!item && [mc respondsToSelector:NSSelectorFromString(@"currentItem")]) {
        raw = ((id (*)(id, SEL))objc_msgSend)(mc, NSSelectorFromString(@"currentItem"));
        item = IRExtractVFSItem(raw);
    }
    Class perfCls = objc_getClass("FCFileDownloadActionsPerformer");
    IRLog(@"[download] 컨테이너=%@ 항목=%@ VFSItem=%@", mc ? NSStringFromClass([mc class]) : @"없음",
          raw ? NSStringFromClass([raw class]) : @"없음", item ? @"찾음" : @"못 찾음");
    if (!item || !perfCls) {
        IRSetDownloadIcon(button, @"exclamationmark.circle");
    } else {
        FCFileDownloadActionsPerformer *perf = ((id (*)(id, SEL))objc_msgSend)(perfCls, @selector(shared));
        [perf setItem:item];
        // 0 = 기본 다운로드 (분석상 0~2 는 addItemToDownloads 경로, 5 삭제, 7 재시도, 9 일시정지, 11 재개)
        [perf performDownloadAction:0 forItem:item];
        IRSetDownloadIcon(button, @"checkmark.circle");
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        IRSetDownloadIcon(button, @"arrow.down.circle");
    });
}

@interface IRDownloadTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(UIButton *)sender;
@end

@implementation IRDownloadTarget
+ (instancetype)shared {
    static IRDownloadTarget *t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ t = [IRDownloadTarget new]; });
    return t;
}
- (void)tapped:(UIButton *)sender {
    IRDownloadCurrent(sender);
}
@end

#pragma mark - Player overlay: 버튼 추가

static id IRGetIvar(id obj, const char *name) {
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    return iv ? object_getIvar(obj, iv) : nil;
}

// 오버레이 상단 버튼 줄(화면비율/PiP 버튼 묶음)에 끼워 넣는다.
// 오버레이가 사라지고 나타날 때 같이 숨겨지고, 모양도 기존 버튼과 맞춰진다.
static void IRInstallButton(UIView *panelView) {
    UIStackView *stack = IRGetIvar(panelView, "_scaleAndPipStackView");
    if (![stack isKindOfClass:UIStackView.class]) stack = IRGetIvar(panelView, "_settingsAndCastButtonsStackView");
    if (![stack isKindOfClass:UIStackView.class]) return;
    if ([stack viewWithTag:kRotateButtonTag]) return;

    // 다운로드 버튼 (회전 버튼 왼쪽)
    UIButton *dl = [UIButton buttonWithType:UIButtonTypeSystem];
    dl.tag = kDownloadButtonTag;
    dl.accessibilityLabel = @"다운로드";
    dl.translatesAutoresizingMaskIntoConstraints = NO;
    dl.tintColor = UIColor.whiteColor;
    [dl addTarget:IRDownloadTarget.shared action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    IRSetDownloadIcon(dl, @"arrow.down.circle");

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = kRotateButtonTag;
    button.accessibilityLabel = @"가로/세로 전환";
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button addTarget:IRRotateTarget.shared action:@selector(tapped:)
     forControlEvents:UIControlEventTouchUpInside];

    // 기존 버튼 하나를 기준으로 색·크기를 맞춘다
    UIView *ref = stack.arrangedSubviews.firstObject;
    // 기존 버튼들은 흰색 이미지를 그대로 쓰므로, 앱 강조색(오렌지)을 물려받지 않게 흰색으로 고정
    button.tintColor = UIColor.whiteColor;
    if ([ref isKindOfClass:UIButton.class]) { button.alpha = ref.alpha; dl.alpha = ref.alpha; }
    [stack addArrangedSubview:dl];
    [stack addArrangedSubview:button];
    for (UIButton *b in @[dl, button]) {
        if (ref) {
            [NSLayoutConstraint activateConstraints:@[
                [b.widthAnchor constraintEqualToAnchor:ref.widthAnchor],
                [b.heightAnchor constraintEqualToAnchor:ref.heightAnchor],
            ]];
        } else {
            [NSLayoutConstraint activateConstraints:@[
                [b.widthAnchor constraintEqualToConstant:44],
                [b.heightAnchor constraintEqualToConstant:44],
            ]];
        }
    }
    IRUpdateButtonImage(button);
}


#pragma mark - 스와이프 탐색: 조작 화면 대신 시간 + 얇은 선만 표시

// 분석 결과: 스와이프 탐색 중 -handlePanGestureSeeking:translation: 이
//   commonModel.currentTime 갱신 → -updateSeeking(탐색 안내) → -showPreciseFFRWWithOffset:
// 순으로 부르고, showPreciseFFRW 가 조작 화면(setControlsHidden:NO)과 가운데 이동량 표시를 띄운다.
// 끝나면 -finishSeeking, -hidePreciseFFRW.
// 조작 화면이 숨겨진 상태에서 시작한 탐색이면 이 표시들을 막고 직접 그린 최소 표시만 보여 준다.
static BOOL gIRSeekActive = NO;
static BOOL gIRMinimalSeek = NO;

static NSString *IRFormatTime(double t) {
    if (!isfinite(t) || t < 0) return @"--:--";
    long s = (long)t;
    long h = s / 3600, m = (s % 3600) / 60, ss = s % 60;
    return h ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", h, m, ss] : [NSString stringWithFormat:@"%ld:%02ld", m, ss];
}

static UILabel *IRMakeLabel(CGFloat size, UIFontWeight weight) {
    UILabel *l = [UILabel new];
    l.font = [UIFont monospacedDigitSystemFontOfSize:size weight:weight];
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    l.layer.shadowColor = UIColor.blackColor.CGColor;
    l.layer.shadowOpacity = 0.7;
    l.layer.shadowRadius = 3;
    l.layer.shadowOffset = CGSizeMake(0, 1);
    return l;
}

static UIView *IRSeekHost(UIView *panel) {
    UIViewController *vc = IRFindVideoController(panel);
    return vc.view ?: panel.superview;
}

static void IRShowSeekOverlay(FCVideoControlPanelBaseView *panel, double offset) {
    UIView *host = IRSeekHost(panel);
    if (!host) return;
    UIView *ov = [host viewWithTag:kSeekOverlayTag];
    if (!ov) {
        ov = [[UIView alloc] initWithFrame:host.bounds];
        ov.tag = kSeekOverlayTag;
        ov.userInteractionEnabled = NO;
        ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UILabel *timeLabel = IRMakeLabel(22, UIFontWeightSemibold); timeLabel.tag = 1;
        UILabel *delta = IRMakeLabel(15, UIFontWeightMedium); delta.tag = 2;
        UIView *track = [UIView new]; track.tag = 3;
        track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
        track.layer.cornerRadius = 1.5;
        UIView *fill = [UIView new]; fill.tag = 4;
        fill.backgroundColor = UIColor.whiteColor;
        fill.layer.cornerRadius = 1.5;
        [ov addSubview:timeLabel]; [ov addSubview:delta]; [ov addSubview:track]; [ov addSubview:fill];
        [host addSubview:ov];
    }
    [host bringSubviewToFront:ov];
    [ov.layer removeAllAnimations];
    ov.alpha = 1;
    ov.frame = host.bounds;

    double dur = [panel playbackDuration];
    id model = [panel commonModel];
    double cur = [model respondsToSelector:@selector(currentTime)] ? [(IRCommonModel *)model currentTime] : 0;

    UILabel *timeLabel = (UILabel *)[ov viewWithTag:1];
    UILabel *delta = (UILabel *)[ov viewWithTag:2];
    timeLabel.text = dur > 0 ? [NSString stringWithFormat:@"%@ / %@", IRFormatTime(cur), IRFormatTime(dur)] : IRFormatTime(cur);
    delta.text = [NSString stringWithFormat:@"%@%@", offset < 0 ? @"−" : @"+", IRFormatTime(fabs(offset))];

    CGRect b = ov.bounds;
    UIEdgeInsets safe = host.safeAreaInsets;
    [timeLabel sizeToFit]; [delta sizeToFit];
    timeLabel.center = CGPointMake(CGRectGetMidX(b), b.size.height * 0.38);
    delta.center = CGPointMake(CGRectGetMidX(b), CGRectGetMaxY(timeLabel.frame) + delta.bounds.size.height / 2 + 4);

    CGFloat left = MAX(16, safe.left + 8), right = MAX(16, safe.right + 8);
    CGFloat width = b.size.width - left - right;
    CGFloat y = b.size.height - MAX(10, safe.bottom + 6) - 3;
    UIView *track = [ov viewWithTag:3], *fill = [ov viewWithTag:4];
    track.frame = CGRectMake(left, y, width, 3);
    double f = dur > 0 ? MIN(1, MAX(0, cur / dur)) : 0;
    fill.frame = CGRectMake(left, y, width * f, 3);
}

static void IREndMinimalSeek(UIView *panel) {
    gIRSeekActive = NO;
    if (!gIRMinimalSeek) return;
    gIRMinimalSeek = NO;
    UIView *ov = [IRSeekHost(panel) viewWithTag:kSeekOverlayTag];
    if (!ov) return;
    [UIView animateWithDuration:0.3 animations:^{ ov.alpha = 0; } completion:^(BOOL done) {
        if (done && ov.alpha == 0) [ov removeFromSuperview];
    }];
}

%hook FCVideoControlPanelView
- (void)layoutSubviews {
    %orig;
    IRInstallButton(self);
    UIButton *button = (UIButton *)[self viewWithTag:kRotateButtonTag];
    if ([button isKindOfClass:UIButton.class]) IRUpdateButtonImage(button); // 기기 회전 시 아이콘 갱신
}
- (void)handlePanGestureSeeking:(id)gesture translation:(CGPoint)translation {
    if (!gIRSeekActive) {
        gIRSeekActive = YES;
        gIRMinimalSeek = [self controlsAreHidden];
    }
    %orig;
}
- (void)showPreciseFFRWWithOffset:(double)offset {
    if (gIRSeekActive && gIRMinimalSeek) { IRShowSeekOverlay(self, offset); return; }
    %orig;
}
- (void)hidePreciseFFRW {
    %orig;
    IREndMinimalSeek(self);
}
- (void)finishSeeking {
    %orig;
    IREndMinimalSeek(self);
}
- (void)showScrubbingHint:(BOOL)show animated:(BOOL)animated {
    if (gIRMinimalSeek && show) return;   // 탐색 속도 안내 문구 숨김
    %orig;
}
%end

%hook FCVideoControlPanelBaseView
- (void)setControlsHidden:(BOOL)hidden animated:(BOOL)animated {
    if (gIRMinimalSeek && !hidden) return; // 최소 표시 중에는 조작 화면을 띄우지 않음
    %orig;
}
%end

#pragma mark - 방향 강제

static UIViewController *IRAnyWindowRoot(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (w.isKeyWindow && w.rootViewController) return w.rootViewController;
        }
    }
    return nil;
}

static BOOL IRVCContainsPlayer(UIViewController *vc, int depth) {
    if (!vc || depth > 8) return NO;
    Class player = objc_getClass(kVideoVCClassName);
    if (player && [vc isKindOfClass:player]) return YES;
    for (UIViewController *c in vc.childViewControllers) {
        if (IRVCContainsPlayer(c, depth + 1)) return YES;
    }
    return IRVCContainsPlayer(vc.presentedViewController, depth + 1);
}

// 플레이어가 화면(어느 창이든)에 있는지
static BOOL IRPlayerOnScreen(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (IRVCContainsPlayer(w.rootViewController, 0)) return YES;
        }
    }
    return NO;
}

static BOOL IRIsPhone(void) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

// 앱 일반 화면(목록 등)이 따를 방향. 0 이면 앱 원래 동작.
// 아이폰에서는 플레이어 밖 화면을 세로로 고정한다.
// (안 그러면 가로로 영상을 닫은 뒤 목록 화면이 다시 가로로 돌아가 버린다)
static UIInterfaceOrientationMask IRContainerMask(void) {
    BOOL playerOnScreen = IRPlayerOnScreen();
    if (playerOnScreen) return gForcedMask;           // 플레이어가 컨테이너 안에 있는 경우
    return IRIsPhone() ? UIInterfaceOrientationMaskPortrait : 0;
}

// 플레이어가 닫히는 중인지 (위에 다른 화면이 덮이는 경우는 아님)
static BOOL IRIsLeaving(UIViewController *vc) {
    for (UIViewController *c = vc; c; c = c.parentViewController) {
        if (c.isBeingDismissed || c.isMovingFromParentViewController) return YES;
    }
    return NO;
}

// 가로 상태로 플레이어를 닫으면 바로 세로로 돌려놓는다.
// (안 하면 iOS 가 방향을 다시 계산할 때까지 몇 초간 가로로 남는다)
static void IRReturnToPortrait(UIViewController *vc) {
    UIWindowScene *scene = vc.view.window.windowScene ?: IRSceneForView(vc.view);
    if (!scene || !UIInterfaceOrientationIsLandscape(scene.interfaceOrientation)) return;

    // 닫히는 동안에도 플레이어가 세로를 허용해야 회전 요청이 받아들여진다
    // (Infuse 의 "가로 모드 고정" 설정이 켜져 있어도 동작하도록). viewDidDisappear 에서 0 으로 풀린다.
    gForcedMask = UIInterfaceOrientationMaskPortrait;
    IRSetNeedsOrientationUpdate(vc);
    [IRAnyWindowRoot() setNeedsUpdateOfSupportedInterfaceOrientations];

    UIWindowSceneGeometryPreferencesIOS *prefs =
        [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskPortrait];
    [scene requestGeometryUpdateWithPreferences:prefs errorHandler:^(NSError *error) {
        NSLog(@"[InfuseRotate] return to portrait failed: %@", error);
    }];
}

%hook FCVideoViewController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return gForcedMask ?: %orig;
}
- (BOOL)shouldAutorotate {
    return gForcedMask ? YES : %orig;
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (IRIsLeaving(vc)) IRReturnToPortrait(vc);
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (vc.presentedViewController) return; // 플레이어 위에 다른 화면이 뜬 경우는 제외
    // 플레이어를 나가면 버튼으로 정한 방향을 풀고, 목록 화면은 세로로 유지
    gForcedMask = 0;
    UIViewController *root = IRAnyWindowRoot();
    [root setNeedsUpdateOfSupportedInterfaceOrientations];
    [root.presentedViewController setNeedsUpdateOfSupportedInterfaceOrientations];

    UIWindowScene *scene = vc.view.window.windowScene ?: root.view.window.windowScene;
    if (IRIsPhone() && scene && UIInterfaceOrientationIsLandscape(scene.interfaceOrientation)) {
        UIWindowSceneGeometryPreferencesIOS *prefs =
            [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskPortrait];
        [scene requestGeometryUpdateWithPreferences:prefs errorHandler:nil];
    }
}
%end

// 회전은 최상위 컨테이너(내비게이션/탭)가 결정하는 경우가 많아서 같이 맞춘다.
%hook UINavigationController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return IRContainerMask() ?: %orig;
}
%end

%hook UITabBarController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return IRContainerMask() ?: %orig;
}
%end

#pragma mark - 재생바 탭으로 구간 이동

static BOOL IRIsInsidePlayerPanel(UIView *view) {
    Class panel = objc_getClass("FCVideoControlPanelBaseView");
    for (UIView *v = view.superview; v; v = v.superview) {
        if (panel && [v isKindOfClass:panel]) return YES;
    }
    return NO;
}

%hook OBSlider
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (IRIsInsidePlayerPanel(self) && self.maximumValue > self.minimumValue) {
        // 썸이 아닌 곳을 눌러도 트래킹이 시작되도록
        if ([self respondsToSelector:@selector(setAllowTrackFromAnyPoint:)]) self.allowTrackFromAnyPoint = YES;

        CGRect track = [self trackRectForBounds:self.bounds];
        CGFloat x = [touch locationInView:self].x;
        CGFloat ratio = track.size.width > 0 ? (x - CGRectGetMinX(track)) / track.size.width : 0;
        ratio = MAX(0, MIN(1, ratio));
        float value = self.minimumValue + (float)ratio * (self.maximumValue - self.minimumValue);

        // 터치한 위치로 값을 먼저 옮긴 뒤 원래 트래킹을 시작한다.
        // 손을 떼면(endTracking) 앱이 원래대로 이 값으로 seek 한다.
        [self setValue:value animated:NO];
        [self sendActionsForControlEvents:UIControlEventValueChanged];
    }
    return %orig;
}
%end

#pragma mark - 파일 탐색: 상세 화면 없이 바로 재생

// FCItemsViewController_iOS -selectedMediaItem:withRepoID: 는 interfaceType == 1 일 때만
// 상세(개요) 화면을 띄우고, 그 외에는 playbackAssistant 로 바로 재생한다 (바이너리 분석 결과).
// 폴더 탐색 중 영상을 고른 그 호출 동안에만 interfaceType 1 을 0 으로 보이게 해서
// 앱 자체의 "바로 재생" 경로를 타게 한다. (다운로드 중 확인, 폴더 목록 이어보기 등은 그대로 유지)
static BOOL gSkipPreplayback = NO;

%hook FCItemsViewController_iOS
- (NSUInteger)interfaceType {
    NSUInteger t = %orig;
    return (gSkipPreplayback && t == 1) ? 0 : t;
}
- (void)selectedMediaItem:(id)item withRepoID:(id)repoID {
    // 파일 탭(공유 폴더 탐색) 중일 때만 적용. 홈/보관함의 영화·시리즈는 기존처럼 상세 화면.
    BOOL browsingFolder = [self remoteFolder] != nil || [self folderItem] != nil;
    gSkipPreplayback = browsingFolder;
    %orig;
    gSkipPreplayback = NO;
}
%end

#pragma mark - Safari 유저스크립트 연동: Referer / User-Agent 전달 (403 대응)

// 유저스크립트는 infuse://x-callback-url/play|save?url=...&ir_referer=...&ir_ua=... 로 호출한다.
// 1) 앱이 URL 을 받을 때(UIOpenURLContext.URL) ir_referer / ir_ua 를 읽어 영상 도메인별로 기억한다.
// 2) Infuse 의 HTTP 스트림 설정(FCURLHTTPInputStreamConfig)이 헤더를 만들 때,
//    기억한 도메인이거나(같은 상위 도메인) 최근 연동 세션의 미디어 조각(.ts/.m4s 등)이면
//    Referer / User-Agent 를 끼워 넣는다. 그 외 서버(포스터·메타데이터 등)에는 붙이지 않는다.
// 앱을 다시 켜도 나중에 저장한 링크를 재생·다운로드할 수 있도록 NSUserDefaults 에 보관한다.

@interface FCURLHTTPInputStreamConfig : NSObject
- (NSString *)url;
@end

@interface FCCurlHTTPRequest : NSObject
- (id)config;
- (NSInteger)statusCode;
- (NSInteger)currentStatusCode;
@end

// ---- 진단 로그: 파일 앱 › 나의 iPhone › Infuse › InfuseRotate-log.txt ----
// 개인 정보 보호를 위해 주소의 ? 뒤(토큰 등)는 기록하지 않는다.
static NSString *IRLogPath(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"InfuseRotate-log.txt"];
}

static NSString *IRShortURL(NSString *url) {
    if (![url isKindOfClass:NSString.class]) return @"(nil)";
    NSRange q = [url rangeOfString:@"?"];
    NSString *s = q.location == NSNotFound ? url : [[url substringToIndex:q.location] stringByAppendingString:@"?…"];
    return s.length > 160 ? [[s substringToIndex:160] stringByAppendingString:@"…"] : s;
}

static void IRLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void IRLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    static dispatch_queue_t q;
    static NSDateFormatter *df;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("InfuseRotate.log", DISPATCH_QUEUE_SERIAL);
        df = [NSDateFormatter new];
        df.dateFormat = @"MM-dd HH:mm:ss";
    });
    NSDate *now = [NSDate date];
    dispatch_async(q, ^{
        NSString *path = IRLogPath();
        NSFileManager *fm = NSFileManager.defaultManager;
        NSDictionary *attr = [fm attributesOfItemAtPath:path error:nil];
        if ([attr fileSize] > 300 * 1024) [fm removeItemAtPath:path error:nil];   // 너무 커지면 새로 시작
        if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:now], msg];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    });
}

static NSString *const kIRRefererStoreKey = @"InfuseRotate.RefererMap";
static NSString *const kIRLastSessionKey = @"InfuseRotate.LastSession";
static NSMutableDictionary *gIRRefererMap = nil;   // baseDomain -> @{r, ua, t}
static NSDictionary *gIRLastSession = nil;         // @{r, ua, t}
static const void *kIRMatchedKey = &kIRMatchedKey;
static const void *kIRLoggedKey = &kIRLoggedKey;
// 쿠키는 민감 정보라 디스크에 저장하지 않고 앱이 켜져 있는 동안만 메모리에 둔다. baseDomain -> cookie
static NSMutableDictionary *gIRCookieMap = nil;

static NSObject *IRRefererLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

// 대략적인 "상위 도메인": a.b.example.com -> example.com, x.example.co.kr -> example.co.kr
static NSString *IRBaseDomain(NSString *host) {
    if (host.length == 0) return nil;
    NSArray<NSString *> *p = [host.lowercaseString componentsSeparatedByString:@"."];
    if (p.count <= 2) return host.lowercaseString;
    NSUInteger take = 2;
    NSString *sld = p[p.count - 2];
    static NSSet *shortSLD;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shortSLD = [NSSet setWithArray:@[@"co", @"com", @"net", @"org", @"ac", @"go", @"or", @"ne", @"gov", @"edu"]]; });
    if (p.lastObject.length == 2 && [shortSLD containsObject:sld] && p.count >= 3) take = 3;
    return [[p subarrayWithRange:NSMakeRange(p.count - take, take)] componentsJoinedByString:@"."];
}

static void IRLoadRefererStore(void) {
    if (gIRRefererMap) return;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSDictionary *saved = [ud dictionaryForKey:kIRRefererStoreKey];
    gIRRefererMap = saved ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    gIRLastSession = [ud dictionaryForKey:kIRLastSessionKey];
}

static void IRRememberReferer(NSURL *openURL) {
    if (!openURL || ![openURL.scheme.lowercaseString hasPrefix:@"infuse"]) return;
    NSURLComponents *c = [NSURLComponents componentsWithURL:openURL resolvingAgainstBaseURL:NO];
    NSString *media = nil, *referer = nil, *ua = nil, *cookie = nil;
    for (NSURLQueryItem *q in c.queryItems) {
        if ([q.name isEqualToString:@"url"]) media = q.value;
        else if ([q.name isEqualToString:@"ir_referer"]) referer = q.value;
        else if ([q.name isEqualToString:@"ir_ua"]) ua = q.value;
        else if ([q.name isEqualToString:@"ir_cookie"]) cookie = q.value;
    }
    // 같은 URL 을 여러 번 읽으므로 한 번만 처리
    static NSString *lastHandled;
    @synchronized (IRRefererLock()) {
        if ([lastHandled isEqualToString:openURL.absoluteString]) return;
        lastHandled = openURL.absoluteString;
    }
    IRLog(@"[open] %@ media=%@ referer=%@ ua=%@ cookie=%lu자",
          openURL.host ?: @"", IRShortURL(media), IRShortURL(referer), ua.length ? @"있음" : @"없음", (unsigned long)cookie.length);
    if (media.length == 0 || referer.length == 0) { IRLog(@"[open] ir_referer 없음 → 유저스크립트 0.3 이상인지 확인"); return; }
    NSString *base = IRBaseDomain([NSURL URLWithString:media].host);
    if (!base) return;
    // 쿠키는 페이지와 영상이 같은 상위 도메인일 때만 의미가 있다
    NSString *pageBase = IRBaseDomain([NSURL URLWithString:referer].host);
    @synchronized (IRRefererLock()) {
        if (!gIRCookieMap) gIRCookieMap = [NSMutableDictionary dictionary];
        if (cookie.length && [pageBase isEqualToString:base]) gIRCookieMap[base] = cookie;
    }
    IRLog(@"[open] 기억함: 영상 도메인=%@ 페이지 도메인=%@ 쿠키적용=%@", base, pageBase ?: @"?",
          (cookie.length && [pageBase isEqualToString:base]) ? @"예" : @"아니오");
    NSDictionary *entry = @{ @"r": referer, @"ua": ua ?: @"", @"t": @([NSDate date].timeIntervalSince1970) };
    @synchronized (IRRefererLock()) {
        IRLoadRefererStore();
        gIRRefererMap[base] = entry;
        // 오래된 항목 정리 (최근 100개 유지)
        if (gIRRefererMap.count > 100) {
            NSArray *keys = [gIRRefererMap keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                return [a[@"t"] compare:b[@"t"]];
            }];
            for (NSUInteger i = 0; i < keys.count - 100; i++) [gIRRefererMap removeObjectForKey:keys[i]];
        }
        gIRLastSession = entry;
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        [ud setObject:gIRRefererMap forKey:kIRRefererStoreKey];
        [ud setObject:entry forKey:kIRLastSessionKey];
    }
}

// 이 주소에 붙일 Referer 정보 (없으면 nil)
static NSDictionary *IRRefererEntryForURL(NSString *urlString) {
    if (urlString.length == 0) return nil;
    NSURL *u = [NSURL URLWithString:urlString];
    if (!u.host) return nil;
    @synchronized (IRRefererLock()) {
        IRLoadRefererStore();
        NSString *base = IRBaseDomain(u.host);
        NSDictionary *e = gIRRefererMap[base];
        if (e) {
            NSString *ck = gIRCookieMap[base];
            if (ck.length) { NSMutableDictionary *m = [e mutableCopy]; m[@"c"] = ck; e = m; }
            NSMutableDictionary *m = [e mutableCopy]; m[@"why"] = @"도메인"; return m;
        }
        // 최근 6시간 안에 연동한 세션이면, 다른 CDN 에서 오는 HLS/미디어 조각에도 적용
        NSDictionary *s = gIRLastSession;
        if (s && [NSDate date].timeIntervalSince1970 - [s[@"t"] doubleValue] < 6 * 3600) {
            static NSSet *mediaExt;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ mediaExt = [NSSet setWithArray:@[@"ts", @"m4s", @"m3u8", @"mp4", @"m4v", @"m4a", @"aac", @"key", @"vtt", @"webm", @"mov", @"mkv"]]; });
            if ([mediaExt containsObject:u.pathExtension.lowercaseString]) {
                NSMutableDictionary *m = [s mutableCopy]; m[@"why"] = @"세션"; return m;
            }
        }
    }
    return nil;
}

static NSDictionary *IRMergeHeaders(NSDictionary *headers, NSDictionary *entry) {
    if (!entry) return headers;
    NSMutableDictionary *h = headers ? [headers mutableCopy] : [NSMutableDictionary dictionary];
    void (^put)(NSString *, NSString *) = ^(NSString *key, NSString *value) {
        if (value.length == 0) return;
        for (id k in h.allKeys) {
            if ([k isKindOfClass:NSString.class] && [k caseInsensitiveCompare:key] == NSOrderedSame) [h removeObjectForKey:k];
        }
        h[key] = value;
    };
    put(@"Referer", entry[@"r"]);
    put(@"User-Agent", entry[@"ua"]);
    put(@"Cookie", entry[@"c"]);
    return h;
}

%hook UIOpenURLContext
- (NSURL *)URL {
    NSURL *u = %orig;
    IRRememberReferer(u);
    return u;
}
%end

%hook FCURLHTTPInputStreamConfig
- (id)initWithURL:(NSString *)url contextProvider:(id)provider headers:(NSDictionary *)headers {
    NSDictionary *entry = IRRefererEntryForURL(url);
    id me = %orig(url, provider, IRMergeHeaders(headers, entry));
    // 이후 리다이렉트로 주소가 바뀌어도 같은 헤더를 유지
    if (me && entry) objc_setAssociatedObject(me, kIRMatchedKey, entry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return me;
}
- (NSDictionary *)headers {
    NSDictionary *h = %orig;
    NSDictionary *entry = objc_getAssociatedObject(self, kIRMatchedKey) ?: IRRefererEntryForURL([self url]);
    NSDictionary *merged = IRMergeHeaders(h, entry);
    if (entry && !objc_getAssociatedObject(self, kIRLoggedKey)) {
        objc_setAssociatedObject(self, kIRLoggedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        IRLog(@"[headers] %@ 적용=%@ 헤더=%@", IRShortURL([self url]),
              entry ? entry[@"why"] ?: @"예" : @"없음",
              [[merged.allKeys valueForKey:@"description"] componentsJoinedByString:@","]);
    }
    return merged;
}
%end

%hook FCCurlHTTPRequest
- (long long)sendWithOffset:(long long)offset cachedLocation:(id)cached dropHost:(BOOL)dropHost timeout:(double)timeout {
    long long r = %orig;
    id cfg = [self config];
    if (!cfg || !objc_getAssociatedObject(cfg, kIRMatchedKey)) return r;   // 연동 요청만 기록
    // 설정 클래스에 따라 url 이 NSString 또는 NSURL 일 수 있다
    id rawURL = [cfg respondsToSelector:@selector(url)] ? [(FCURLHTTPInputStreamConfig *)cfg url] : nil;
    NSString *url = [rawURL isKindOfClass:NSURL.class] ? [(NSURL *)rawURL absoluteString] : rawURL;
    NSInteger code = [self respondsToSelector:@selector(statusCode)] ? [self statusCode] : -1;
    IRLog(@"[http] %@ 결과=%lld 상태코드=%ld", IRShortURL(url), r, (long)code);
    return r;
}
%end

// 장면(scene) 경로가 아닌 앱 델리게이트 경로로 URL 이 들어오는 경우 대비
%hook FCAppDelegate
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)options {
    IRRememberReferer(url);
    return %orig;
}
%end

// AppDelegate 의 application:supportedInterfaceOrientationsForWindow: 가 제한하는 경우 대비
static UIInterfaceOrientationMask (*orig_supportedForWindow)(id, SEL, UIApplication *, UIWindow *);
static UIInterfaceOrientationMask hook_supportedForWindow(id self, SEL _cmd, UIApplication *app, UIWindow *window) {
    if (gForcedMask) return gForcedMask;
    return orig_supportedForWindow(self, _cmd, app, window);
}

%ctor {
    Class videoVC = objc_getClass(kVideoVCClassName) ?: objc_getClass("FCVideoViewController");
    %init(FCVideoViewController = videoVC);
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) {
        id delegate = UIApplication.sharedApplication.delegate;
        SEL sel = @selector(application:supportedInterfaceOrientationsForWindow:);
        Class cls = delegate ? [delegate class] : Nil;
        Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
        if (m) {
            // CydiaSubstrate 없이 ObjC 런타임만으로 교체 (사이드로딩 환경 호환)
            orig_supportedForWindow = (void *)method_getImplementation(m);
            if (!class_addMethod(cls, sel, (IMP)hook_supportedForWindow, method_getTypeEncoding(m))) {
                method_setImplementation(m, (IMP)hook_supportedForWindow);
            }
        }
    }];
}
