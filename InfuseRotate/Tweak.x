// InfuseRotate
// 재생 화면 상단에 가로/세로 전환 버튼을 추가한다.
// iOS 기기의 "세로 화면 방향 잠금"이 켜져 있어도 requestGeometryUpdate 로 강제 회전한다.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <substrate.h>

// 0 = 강제하지 않음(앱 기본 동작), 그 외 = 강제할 방향 마스크
static UIInterfaceOrientationMask gForcedMask = 0;
static const NSInteger kRotateButtonTag = 0x524F5441; // 'ROTA'

@interface FCVideoViewController : UIViewController
@end

@interface FCVideoControlPanelView : UIView
- (UIView *)topPanel;
@end

#pragma mark - Helpers

static UIViewController *IRFindVideoController(UIResponder *responder) {
    Class cls = objc_getClass("FCVideoViewController");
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
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    [button setImage:[UIImage systemImageNamed:name withConfiguration:cfg] forState:UIControlStateNormal];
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

static void IRInstallButton(UIView *panelView) {
    UIView *topPanel = nil;
    if ([panelView respondsToSelector:@selector(topPanel)]) topPanel = [(id)panelView topPanel];
    if (![topPanel isKindOfClass:UIView.class]) return;

    UIButton *button = (UIButton *)[topPanel viewWithTag:kRotateButtonTag];
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = kRotateButtonTag;
        button.tintColor = UIColor.whiteColor;
        button.accessibilityLabel = @"가로/세로 전환";
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [button addTarget:IRRotateTarget.shared action:@selector(tapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [topPanel addSubview:button];

        // 상단 패널 가운데에 배치 (위치를 바꾸려면 이 제약조건만 수정)
        [NSLayoutConstraint activateConstraints:@[
            [button.centerXAnchor constraintEqualToAnchor:topPanel.centerXAnchor],
            [button.centerYAnchor constraintEqualToAnchor:topPanel.centerYAnchor],
            [button.widthAnchor constraintEqualToConstant:44],
            [button.heightAnchor constraintEqualToConstant:44],
        ]];
    }
    [topPanel bringSubviewToFront:button];
    IRUpdateButtonImage(button);
}

%hook FCVideoControlPanelView
- (void)layoutSubviews {
    %orig;
    IRInstallButton(self);
}
%end

#pragma mark - 방향 강제

%hook FCVideoViewController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return gForcedMask ?: %orig;
}
- (BOOL)shouldAutorotate {
    return gForcedMask ? YES : %orig;
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    // 플레이어를 나가면 앱 기본 회전 동작으로 복귀
    if (!self.presentedViewController) gForcedMask = 0;
}
%end

// 플레이어가 컨테이너 안에 있을 때 컨테이너가 방향을 결정하므로, 강제 중일 때만 덮어쓴다.
%hook UINavigationController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return gForcedMask ?: %orig;
}
%end

%hook UITabBarController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return gForcedMask ?: %orig;
}
%end

// AppDelegate 의 application:supportedInterfaceOrientationsForWindow: 가 제한하는 경우 대비
static UIInterfaceOrientationMask (*orig_supportedForWindow)(id, SEL, UIApplication *, UIWindow *);
static UIInterfaceOrientationMask hook_supportedForWindow(id self, SEL _cmd, UIApplication *app, UIWindow *window) {
    if (gForcedMask) return gForcedMask;
    return orig_supportedForWindow(self, _cmd, app, window);
}

%ctor {
    %init;
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) {
        id delegate = UIApplication.sharedApplication.delegate;
        SEL sel = @selector(application:supportedInterfaceOrientationsForWindow:);
        if (delegate && class_getInstanceMethod([delegate class], sel)) {
            MSHookMessageEx([delegate class], sel, (IMP)hook_supportedForWindow, (IMP *)&orig_supportedForWindow);
        }
    }];
}
