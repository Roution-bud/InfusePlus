// InfuseRotate
// 1) 재생 화면 상단에 가로/세로 전환 버튼을 추가한다.
//    iOS 기기의 "세로 화면 방향 잠금"이 켜져 있어도 requestGeometryUpdate 로 강제 회전한다.
// 2) 재생바(OBSlider)를 탭하면 그 위치로 바로 이동한다.
// 3) 파일(폴더) 탐색 중 영상을 탭하면 상세(개요) 화면 없이 바로 재생한다.
// 4) 아이폰에서 플레이어 밖(목록 화면)은 세로로 유지한다.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// 0 = 강제하지 않음(앱 기본 동작), 그 외 = 강제할 방향 마스크
static UIInterfaceOrientationMask gForcedMask = 0;
static const NSInteger kRotateButtonTag = 0x524F5441; // 'ROTA'

// 플레이어 VC 는 Swift 클래스라 런타임 이름이 맹글링되어 있다.
static const char *kVideoVCClassName = "_TtC6infuse21FCVideoViewController";

@interface FCVideoViewController : UIViewController
@end

@interface FCVideoControlPanelView : UIView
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
    if ([ref isKindOfClass:UIButton.class]) button.alpha = ref.alpha;
    [stack addArrangedSubview:button];
    if (ref) {
        [NSLayoutConstraint activateConstraints:@[
            [button.widthAnchor constraintEqualToAnchor:ref.widthAnchor],
            [button.heightAnchor constraintEqualToAnchor:ref.heightAnchor],
        ]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            [button.widthAnchor constraintEqualToConstant:44],
            [button.heightAnchor constraintEqualToConstant:44],
        ]];
    }
    IRUpdateButtonImage(button);
}

%hook FCVideoControlPanelView
- (void)layoutSubviews {
    %orig;
    IRInstallButton(self);
    UIButton *button = (UIButton *)[self viewWithTag:kRotateButtonTag];
    if ([button isKindOfClass:UIButton.class]) IRUpdateButtonImage(button); // 기기 회전 시 아이콘 갱신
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
