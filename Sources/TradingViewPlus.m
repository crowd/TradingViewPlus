#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif
#import <WebKit/WebKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#include <string.h>

extern void MSHookMessageEx(Class cls, SEL selector, IMP replacement, IMP *original);

static NSString *const TVPChartScript = @
"(() => {\n"
"  try { window.localStorage.setItem('forcefeaturetoggle.mobile-ads-ios', 'false'); } catch {}\n"
"  const disabledFlags = [\n"
"    'mobile-ads-ios', 'enable_ad_block_detect', 'review_popup_on_chart',\n"
"    'paper_competition_promo_mobile',\n"
"    'paper_competition_started_dialog_show_free', 'paper_competition_started_dialog_show_pro',\n"
"    'paper_competition_banner_show_free', 'paper_competition_banner_show_pro',\n"
"    'paper_community_contests_banner_mobile',\n"
"    'paper_community_contests_banner_show_free', 'paper_community_contests_banner_show_pro'\n"
"  ];\n"
"  const applyOverrides = (value) => {\n"
"    if (value && typeof value === 'object') {\n"
"      // -1 takes precedence over account and local overrides. Push updates write to this same object.\n"
"      for (const key of disabledFlags) {\n"
"        try {\n"
"          Object.defineProperty(value, key, {configurable: true, enumerable: true, get: () => -1, set() {}});\n"
"        } catch {\n"
"          try { value[key] = -1; } catch {}\n"
"        }\n"
"      }\n"
"    }\n"
"    return value;\n"
"  };\n"
"  let flags = applyOverrides(window.featureToggleState);\n"
"  try {\n"
"    Object.defineProperty(window, 'featureToggleState', {\n"
"      configurable: true,\n"
"      get: () => flags,\n"
"      set(value) { flags = applyOverrides(value); }\n"
"    });\n"
"  } catch {}\n"
"  const installStyle = () => {\n"
"    if (document.getElementById('tvp-ad-style')) return;\n"
"    const parent = document.head || document.documentElement;\n"
"    if (!parent) return;\n"
"    const style = document.createElement('style');\n"
"    style.id = 'tvp-ad-style';\n"
"    style.textContent = '#charting-ad{display:none!important;visibility:hidden!important;pointer-events:none!important;}';\n"
"    parent.appendChild(style);\n"
"  };\n"
"  if (document.documentElement) {\n"
"    installStyle();\n"
"  } else {\n"
"    const observer = new MutationObserver(() => {\n"
"      if (!document.documentElement) return;\n"
"      observer.disconnect();\n"
"      installStyle();\n"
"    });\n"
"    observer.observe(document, {childList: true});\n"
"  }\n"
"  document.addEventListener('DOMContentLoaded', installStyle, {once: true});\n"
"})();";

static void (*TVPOriginalAddUserScript)(id self, SEL selector, WKUserScript *script);
static Class TVPChartControllerClass;
static char TVPChartScriptInstalledKey;
static char TVPChartRulesInstalledKey;
static NSString *const TVPChartRulesID = @"TradingViewPlus.ChartAdHosts.v1";
static NSString *const TVPChartRulesJSON = @
"[{\"trigger\":{\"url-filter\":\"^https?://([a-z0-9.-]+\\\\.)?doubleclick\\\\.net(:[0-9]+)?/\"},\"action\":{\"type\":\"block\"}},"
"{\"trigger\":{\"url-filter\":\"^https?://([a-z0-9.-]+\\\\.)?googlesyndication\\\\.com(:[0-9]+)?/\"},\"action\":{\"type\":\"block\"}},"
"{\"trigger\":{\"url-filter\":\"^https?://([a-z0-9.-]+\\\\.)?googletagservices\\\\.com(:[0-9]+)?/\"},\"action\":{\"type\":\"block\"}}]";

// When the first chart races WebKit's asynchronous rule store, the captured GPT
// loader appends this exact script and then sets onerror to resolve its promise.
static NSString *const TVPColdChartGPTGuard = @
"(() => { try {\n"
"  const target = HTMLHeadElement.prototype;\n"
"  const append = target.appendChild;\n"
"  Object.defineProperty(target, 'appendChild', {configurable:true, writable:true, value:function(node) {\n"
"    if (this === document.head && node instanceof HTMLScriptElement &&\n"
"        node.src === 'https://securepubads.g.doubleclick.net/tag/js/gpt.js') {\n"
"      queueMicrotask(() => node.dispatchEvent(new Event('error')));\n"
"      return node;\n"
"    }\n"
"    return Reflect.apply(append, this, arguments);\n"
"  }});\n"
"} catch {} })();\n";

// WebKit's rule store callbacks and configuration APIs run on the main thread.
static WKContentRuleList *TVPChartRules;
static NSHashTable<WKUserContentController *> *TVPPendingChartControllers;
static BOOL TVPChartRulesBusy;
static NSUInteger TVPChartRulesFailures;

static void TVPAttachChartRules(WKUserContentController *controller) {
    if (!objc_getAssociatedObject(controller, &TVPChartRulesInstalledKey)) {
        [controller addContentRuleList:TVPChartRules];
        objc_setAssociatedObject(controller, &TVPChartRulesInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void TVPPrepareChartRules(void);

static void TVPFinishChartRules(WKContentRuleList *rules, NSError *error) {
    if (rules) {
        TVPChartRules = rules;
        for (WKUserContentController *controller in TVPPendingChartControllers) {
            TVPAttachChartRules(controller);
        }
        [TVPPendingChartControllers removeAllObjects];
        TVPChartRulesBusy = NO;
        return;
    }

    os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] chart rule list unavailable: %{public}@",
                 error.localizedDescription);
    TVPChartRulesFailures++;
    if (TVPChartRulesFailures <= 2) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, TVPChartRulesFailures * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            TVPChartRulesBusy = NO;
            TVPPrepareChartRules();
        });
    } else {
        // A later bootstrap may retry even when both scheduled retries failed.
        TVPChartRulesBusy = NO;
    }
}

static void TVPPrepareChartRules(void) {
    if (TVPChartRules || TVPChartRulesBusy) return;
    TVPChartRulesBusy = YES;
    WKContentRuleListStore *store = WKContentRuleListStore.defaultStore;
    if (!store) {
        TVPFinishChartRules(nil, nil);
        return;
    }
    [store lookUpContentRuleListForIdentifier:TVPChartRulesID completionHandler:^(WKContentRuleList *rules, __unused NSError *error) {
        if (rules) {
            TVPFinishChartRules(rules, nil);
            return;
        }
        [store compileContentRuleListForIdentifier:TVPChartRulesID encodedContentRuleList:TVPChartRulesJSON
                                completionHandler:^(WKContentRuleList *compiled, NSError *compileError) {
            TVPFinishChartRules(compiled, compileError);
        }];
    }];
}

static BOOL TVPRequestChartRules(WKUserContentController *controller) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ TVPRequestChartRules(controller); });
        return NO;
    }
    if (TVPChartRules) {
        TVPAttachChartRules(controller);
        return YES;
    }
    if (!TVPPendingChartControllers) TVPPendingChartControllers = NSHashTable.weakObjectsHashTable;
    [TVPPendingChartControllers addObject:controller];
    TVPPrepareChartRules();
    return NO;
}

static BOOL TVPIsChartBootstrap(NSString *source) {
    return [source containsString:@"window.__initialEnabledFeaturesets"] &&
           [source containsString:@"window.__initialDisabledFeaturesets"] &&
           [source containsString:@"window.chartBottomCornerRadius"];
}

static void TVPAddUserScript(id self, SEL selector, WKUserScript *script) {
    if (TVPOriginalAddUserScript) {
        TVPOriginalAddUserScript(self, selector, script);
    }

    if (object_getClass(self) != TVPChartControllerClass || !script || !TVPIsChartBootstrap(script.source)) {
        return;
    }
    BOOL rulesReady = TVPRequestChartRules(self);
    if (objc_getAssociatedObject(self, &TVPChartScriptInstalledKey)) return;
    objc_setAssociatedObject(self, &TVPChartScriptInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *source = rulesReady ? TVPChartScript : [TVPColdChartGPTGuard stringByAppendingString:TVPChartScript];
    WKUserScript *adScript = [[WKUserScript alloc] initWithSource:source
                                                   injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                forMainFrameOnly:YES];
    if (TVPOriginalAddUserScript) {
        TVPOriginalAddUserScript(self, selector, adScript);
    }
    os_log(OS_LOG_DEFAULT, "[TradingViewPlus] chart ad blocker installed");
}

#if TARGET_OS_IPHONE
static NSUserDefaults *TVPStandardDefaults;
static id (*TVPOriginalDefaultsObject)(NSUserDefaults *, SEL, NSString *);

static id TVPLaunchPromoPreference(NSUserDefaults *self, SEL selector, NSString *key) {
    if (self == TVPStandardDefaults) {
        // Build 7 checks these display-history keys before registering a modal coordinator.
        if ([key isEqualToString:@"fullscreenEarlyBirdPromoLastDisplayedLaunchCount"] &&
            objc_lookUpClass("_TtC19SubscriptionsModule29FullscreenPromoViewController")) {
            id count = TVPOriginalDefaultsObject(self, selector, @"launchCountKey");
            if (!count) return @0; // AppLaunchDateStore's initial count.
            if ([count isKindOfClass:NSNumber.class]) return count;
        }
        if (([key hasPrefix:@"mobile_black_friday"] || [key hasPrefix:@"mobile_cyber_monday"]) &&
            objc_lookUpClass("_TtC19SubscriptionsModule29BlackFridaySaleViewController")) {
            static NSRegularExpression *displayKey;
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                NSString *pattern = @"\\A(?:mobile_black_friday|mobile_cyber_monday)[0-9]{4}-[0-9]{2}-[0-9]{2}"
                                     @"(?:PromoShown|LastAppereanceOfPromoScreensDate)\\z";
                displayKey = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
            });
            if ([displayKey numberOfMatchesInString:key options:0 range:NSMakeRange(0, key.length)]) {
                return [key hasSuffix:@"PromoShown"] ? @YES : NSDate.date;
            }
        }
    }
    return TVPOriginalDefaultsObject(self, selector, key);
}

static void (*TVPOriginalPresent)(UIViewController *self, SEL selector, UIViewController *presented, BOOL animated, void (^completion)(void));

static BOOL TVPIsWrappedLaunchPromotion(UIViewController *presented) {
    if (!presented || object_getClass(presented) != objc_lookUpClass("_TtC13TradingViewUI20NavigationController")) return NO;
    NSArray<UIViewController *> *stack = ((UINavigationController *)presented).viewControllers;
    if (stack.count != 1) return NO;
    NSArray<UIViewController *> *children = presented.childViewControllers;
    if (children.count != 1 || children.firstObject != stack.firstObject) return NO;
    Class child = object_getClass(stack.firstObject);
    return child == objc_lookUpClass("_TtC19SubscriptionsModule29BlackFridaySaleViewController") ||
           child == objc_lookUpClass("_TtC19SubscriptionsModule29FullscreenPromoViewController");
}

static void TVPPresent(UIViewController *self, SEL selector, UIViewController *presented, BOOL animated, void (^completion)(void)) {
    static Class fullscreenPromoClass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fullscreenPromoClass = NSClassFromString(@"_TtC19SubscriptionsModule29FullscreenPromoViewController");
    });

    if (fullscreenPromoClass && [presented isKindOfClass:fullscreenPromoClass]) {
        os_log(OS_LOG_DEFAULT, "[TradingViewPlus] suppressed fullscreen promotion");
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }

    if (TVPOriginalPresent && TVPIsWrappedLaunchPromotion(presented) &&
        !presented.presentingViewController && !presented.presentedViewController) {
        UIView *view = presented.view;
        BOOL wasHidden = view.hidden;
        view.hidden = YES;
        // UIKit dismissal lets the app's navigation delegate unregister its sale coordinator.
        TVPOriginalPresent(self, selector, presented, NO, ^{
            void (^finish)(void) = ^{
                view.hidden = wasHidden;
                if (completion) completion();
            };
            if (presented.presentingViewController && !presented.presentedViewController && TVPIsWrappedLaunchPromotion(presented)) {
                [presented dismissViewControllerAnimated:NO completion:finish];
            } else {
                finish();
            }
        });
        // UIKit may reject a detached or occupied presenter without a callback.
        UIViewController *currentModal = self.presentedViewController;
        BOOL detached = !self.viewIfLoaded.window && !self.parentViewController && !self.presentingViewController;
        if (!presented.presentingViewController && !presented.isBeingPresented &&
            (detached || (currentModal && currentModal != presented))) {
            view.hidden = wasHidden;
        }
        return;
    }

    if (TVPOriginalPresent) {
        TVPOriginalPresent(self, selector, presented, animated, completion);
    }
}
#endif

static BOOL TVPInstallMessageHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls || !class_getInstanceMethod(cls, selector)) {
        return NO;
    }
    MSHookMessageEx(cls, selector, replacement, original);
    return class_getInstanceMethod(cls, selector) &&
           method_getImplementation(class_getInstanceMethod(cls, selector)) == replacement;
}

#if TARGET_OS_IPHONE
typedef struct {
    Class viewClass;
    CGSize (*originalSizeThatFits)(UIView *, SEL, CGSize);
} TVPCampaignHeaderHook;

static TVPCampaignHeaderHook TVPSalesHeader, TVPOfferHeader, TVPPrePromoHeader, TVPYearResultsHeader;
static Class TVPWatchlistHeaderClass;
static Class TVPTableHeaderContainerClass;
static void (*TVPOriginalContainerSetFrame)(UIView *, SEL, CGRect);

typedef struct {
    Class cls;
    BOOL (*matchesOwner)(UIView *);
    void (*originalSetHidden)(UIView *, SEL, BOOL);
    void (*originalDidMoveToSuperview)(UIView *, SEL);
} TVPScopedView;

static TVPScopedView TVPBlackFridayCard, TVPOfferCard, TVPSubscriptionCard, TVPReferralWrapper, TVPSaleFooter;
static Class TVPMenuHeaderClass, TVPReferralBannerClass, TVPFooterClass, TVPAddSymbolClass;
static BOOL TVPMenuEnabled, TVPReferralEnabled, TVPFooterEnabled;

static UIView *TVPOnlyChild(UIView *view) {
    NSArray<UIView *> *children = view.subviews;
    return children.count == 1 ? children.firstObject : nil;
}

// The association means the app wanted this view visible before we hid it.
static void TVPApplyVisibility(TVPScopedView *scope, UIView *view, BOOL suppress) {
    if (suppress) {
        if (!view.hidden) {
            objc_setAssociatedObject(view, scope, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            scope->originalSetHidden(view, @selector(setHidden:), YES);
        }
    } else if (objc_getAssociatedObject(view, scope)) {
        objc_setAssociatedObject(view, scope, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        scope->originalSetHidden(view, @selector(setHidden:), NO);
    }
}

static BOOL TVPUpdateVisibility(TVPScopedView *scope, UIView *view) {
    if (!view || object_getClass(view) != scope->cls || !scope->matchesOwner) return NO;
    BOOL suppress = scope->matchesOwner(view);
    TVPApplyVisibility(scope, view, suppress);
    return suppress;
}

static BOOL TVPIsMountedReferral(UIView *widget) {
    if (!TVPReferralEnabled || object_getClass(widget) != TVPReferralWrapper.cls) return NO;
    UIView *header = widget.superview;
    UIView *container = header.superview;
    return object_getClass(header) == TVPWatchlistHeaderClass &&
           object_getClass(container) == TVPTableHeaderContainerClass &&
           TVPOnlyChild(container) == header && TVPOnlyChild(header) == widget &&
           object_getClass(TVPOnlyChild(widget)) == TVPReferralBannerClass;
}

static CGSize TVPCampaignSizeThatFits(TVPCampaignHeaderHook *hook, UIView *self, SEL selector, CGSize size) {
    if (object_getClass(self) != hook->viewClass) {
        return hook->originalSizeThatFits(self, selector, size);
    }
    if (!self.hidden) {
        self.hidden = YES;
    }
    return CGSizeMake(size.width, 0);
}

static CGSize TVPSalesHeaderSizeThatFits(UIView *self, SEL selector, CGSize size) {
    return TVPCampaignSizeThatFits(&TVPSalesHeader, self, selector, size);
}

static CGSize TVPOfferHeaderSizeThatFits(UIView *self, SEL selector, CGSize size) {
    return TVPCampaignSizeThatFits(&TVPOfferHeader, self, selector, size);
}

static CGSize TVPPrePromoHeaderSizeThatFits(UIView *self, SEL selector, CGSize size) {
    return TVPCampaignSizeThatFits(&TVPPrePromoHeader, self, selector, size);
}

static CGSize TVPYearResultsHeaderSizeThatFits(UIView *self, SEL selector, CGSize size) {
    return TVPCampaignSizeThatFits(&TVPYearResultsHeader, self, selector, size);
}

static BOOL TVPContainsMountedCampaign(UIView *container) {
    if (object_getClass(container) != TVPTableHeaderContainerClass) {
        return NO;
    }
    NSArray<UIView *> *subviews = container.subviews;
    UIView *header = subviews.firstObject;
    if (subviews.count != 1 || object_getClass(header) != TVPWatchlistHeaderClass) {
        return NO;
    }
    NSArray<UIView *> *content = header.subviews;
    if (content.count != 1) {
        return NO;
    }
    UIView *child = content.firstObject;
    Class cls = object_getClass(child);
    return cls == TVPSalesHeader.viewClass || cls == TVPOfferHeader.viewClass || cls == TVPPrePromoHeader.viewClass ||
           cls == TVPYearResultsHeader.viewClass || TVPUpdateVisibility(&TVPReferralWrapper, child);
}

static void TVPContainerSetFrame(UIView *self, SEL selector, CGRect frame) {
    // The controller adds 26 points of padding even when the campaign measures zero.
    if (frame.size.height != 0 && TVPContainsMountedCampaign(self)) {
        frame.size.height = 0;
    }
    TVPOriginalContainerSetFrame(self, selector, frame);
}

static BOOL TVPInstallTypedHook(Class cls, Class signatureClass, SEL selector, IMP replacement, IMP *original) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    Method expected = class_getInstanceMethod(signatureClass, selector);
    const char *types = method ? method_getTypeEncoding(method) : NULL;
    const char *expectedTypes = expected ? method_getTypeEncoding(expected) : NULL;
    if (types && expectedTypes && strcmp(types, expectedTypes) == 0) {
        // Forward safely even if ElleKit installs the replacement before returning the original.
        *original = method_getImplementation(method);
        if (TVPInstallMessageHook(cls, selector, replacement, original)) {
            return YES;
        }
    }
    os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] failed to install -[%{public}@ %{public}s]",
                 NSStringFromClass(cls), sel_getName(selector));
    return NO;
}

static Class TVPViewClass(NSString *name) {
    Class cls = NSClassFromString(name);
    if (cls && [cls isSubclassOfClass:UIView.class]) return cls;
    os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] missing view class %{public}@", name);
    return Nil;
}

static Class TVPInstallWatchlistHook(NSString *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = TVPViewClass(className);
    return cls && TVPInstallTypedHook(cls, UIView.class, selector, replacement, original) ? cls : Nil;
}

static BOOL TVPInstallVisibilityHooks(TVPScopedView *scope, BOOL (*matchesOwner)(UIView *)) {
    scope->matchesOwner = matchesOwner;
    IMP setHidden = imp_implementationWithBlock(^(UIView *view, BOOL hidden) {
        BOOL suppress = object_getClass(view) == scope->cls && matchesOwner(view);
        objc_setAssociatedObject(view, scope, suppress && !hidden ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        scope->originalSetHidden(view, @selector(setHidden:), suppress || hidden);
    });
    if (!TVPInstallTypedHook(scope->cls, UIView.class, @selector(setHidden:), setHidden,
                             (IMP *)&scope->originalSetHidden)) return NO;
    IMP didMove = imp_implementationWithBlock(^(UIView *view) {
        scope->originalDidMoveToSuperview(view, @selector(didMoveToSuperview));
        TVPUpdateVisibility(scope, view);
    });
    return TVPInstallTypedHook(scope->cls, UIView.class, @selector(didMoveToSuperview), didMove,
                               (IMP *)&scope->originalDidMoveToSuperview);
}

static void TVPInstallWatchlistCampaignHooks(void) {
    TVPWatchlistHeaderClass = NSClassFromString(@"_TtC15WatchlistModule19WatchlistHeaderView");
    if (!TVPWatchlistHeaderClass) {
        os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] missing WatchlistHeaderView; skipping watchlist hooks");
        return;
    }
    TVPTableHeaderContainerClass = TVPInstallWatchlistHook(@"_TtC15WatchlistModule33WatchlistTableHeaderContainerView",
                                                          @selector(setFrame:), (IMP)TVPContainerSetFrame,
                                                          (IMP *)&TVPOriginalContainerSetFrame);
    if (!TVPTableHeaderContainerClass) {
        return;
    }
    SEL fit = @selector(sizeThatFits:);
    TVPSalesHeader.viewClass = TVPInstallWatchlistHook(@"_TtC15WatchlistModule29WatchlistPromoSalesHeaderView",
                                                     fit, (IMP)TVPSalesHeaderSizeThatFits,
                                                     (IMP *)&TVPSalesHeader.originalSizeThatFits);
    TVPOfferHeader.viewClass = TVPInstallWatchlistHook(@"_TtC15WatchlistModule35WatchlistPromotionalOfferHeaderView",
                                                     fit, (IMP)TVPOfferHeaderSizeThatFits,
                                                     (IMP *)&TVPOfferHeader.originalSizeThatFits);
    TVPPrePromoHeader.viewClass = TVPInstallWatchlistHook(@"_TtC15WatchlistModule27WatchlistPrePromoHeaderView",
                                                        fit, (IMP)TVPPrePromoHeaderSizeThatFits,
                                                        (IMP *)&TVPPrePromoHeader.originalSizeThatFits);
    TVPYearResultsHeader.viewClass = TVPInstallWatchlistHook(@"_TtC15WatchlistModule30WatchlistYearResultsHeaderView",
                                                            fit, (IMP)TVPYearResultsHeaderSizeThatFits,
                                                            (IMP *)&TVPYearResultsHeader.originalSizeThatFits);
}

static CGSize (*TVPOriginalMenuFit)(UIView *, SEL, CGSize);
static void (*TVPOriginalMenuLayout)(UIView *, SEL);

static BOOL TVPIsMenuCard(UIView *view) {
    return TVPMenuEnabled && object_getClass(view.superview) == TVPMenuHeaderClass;
}

static void TVPUpdateMenuCards(UIView *header) {
    if (!TVPMenuEnabled || object_getClass(header) != TVPMenuHeaderClass) return;
    for (UIView *child in header.subviews) {
        TVPUpdateVisibility(&TVPBlackFridayCard, child);
        TVPUpdateVisibility(&TVPOfferCard, child);
        TVPUpdateVisibility(&TVPSubscriptionCard, child);
    }
}

static CGSize TVPMenuFit(UIView *self, SEL selector, CGSize size) {
    TVPUpdateMenuCards(self);
    return TVPOriginalMenuFit(self, selector, size);
}

static void TVPMenuLayout(UIView *self, SEL selector) {
    TVPUpdateMenuCards(self);
    TVPOriginalMenuLayout(self, selector);
}

static void TVPInstallMenuHooks(void) {
    TVPMenuHeaderClass = TVPViewClass(@"_TtC10MenuModule23MenuHeaderContainerView");
    TVPBlackFridayCard.cls = TVPViewClass(@"_TtC13TradingViewUI21BlackFridayBannerView");
    TVPOfferCard.cls = TVPViewClass(@"_TtC13TradingViewUI26PromotionalOfferBannerView");
    if (!TVPMenuHeaderClass || !TVPBlackFridayCard.cls || !TVPOfferCard.cls) return;
    TVPMenuEnabled = TVPInstallVisibilityHooks(&TVPBlackFridayCard, TVPIsMenuCard) &&
                     TVPInstallVisibilityHooks(&TVPOfferCard, TVPIsMenuCard) &&
                     TVPInstallTypedHook(TVPMenuHeaderClass, UIView.class, @selector(sizeThatFits:),
                                         (IMP)TVPMenuFit, (IMP *)&TVPOriginalMenuFit) &&
                     TVPInstallTypedHook(TVPMenuHeaderClass, UIView.class, @selector(layoutSubviews),
                                         (IMP)TVPMenuLayout, (IMP *)&TVPOriginalMenuLayout);
    if (TVPMenuEnabled) {
        // The ordinary subscription entry lives in MenuCardsContainerView.
        TVPSubscriptionCard.cls = TVPViewClass(@"_TtC10MenuModule24MenuSubscriptionCardView");
        if (TVPSubscriptionCard.cls && !TVPInstallVisibilityHooks(&TVPSubscriptionCard, TVPIsMenuCard)) {
            TVPSubscriptionCard.cls = Nil;
        }
    }
}

static CGSize (*TVPOriginalReferralFit)(UIView *, SEL, CGSize);

static CGSize TVPReferralFit(UIView *self, SEL selector, CGSize size) {
    if (TVPUpdateVisibility(&TVPReferralWrapper, self)) return CGSizeMake(size.width, 0);
    return TVPOriginalReferralFit(self, selector, size);
}

// A host can be detached with the widget still inside it. Observe changes at each
// link so that a hidden wrapper immediately regains its app-requested visibility.
typedef struct {
    void (*originalAdded)(UIView *, SEL, UIView *);
    void (*originalRemoving)(UIView *, SEL, UIView *);
} TVPSubviewHooks;

static TVPSubviewHooks TVPContainerSubviews, TVPHeaderSubviews, TVPWidgetSubviews;

static void TVPRefreshReferralSubtree(UIView *view, UIView *removing) {
    if (!TVPReferralEnabled) return;
    Class cls = object_getClass(view);
    if (cls == TVPReferralWrapper.cls) {
        BOOL brokenLink = removing && (view == removing || view.superview == removing ||
                                       TVPOnlyChild(view) == removing);
        TVPApplyVisibility(&TVPReferralWrapper, view, !brokenLink && TVPIsMountedReferral(view));
    } else if (cls == TVPTableHeaderContainerClass || cls == TVPWatchlistHeaderClass) {
        Class childClass = cls == TVPTableHeaderContainerClass ? TVPWatchlistHeaderClass : TVPReferralWrapper.cls;
        for (UIView *child in view.subviews) {
            if (object_getClass(child) == childClass) TVPRefreshReferralSubtree(child, removing);
        }
    }
}

static BOOL TVPInstallSubviewHooks(Class cls, TVPSubviewHooks *hooks, void (*refresh)(UIView *, UIView *)) {
    IMP added = imp_implementationWithBlock(^(UIView *view, UIView *child) {
        hooks->originalAdded(view, @selector(didAddSubview:), child);
        if (object_getClass(view) == cls) refresh(view, nil);
    });
    IMP removing = imp_implementationWithBlock(^(UIView *view, UIView *child) {
        if (object_getClass(view) == cls) refresh(view, child);
        hooks->originalRemoving(view, @selector(willRemoveSubview:), child);
    });
    return TVPInstallTypedHook(cls, UIView.class, @selector(didAddSubview:), added, (IMP *)&hooks->originalAdded) &&
           TVPInstallTypedHook(cls, UIView.class, @selector(willRemoveSubview:), removing, (IMP *)&hooks->originalRemoving);
}

static void TVPInstallReferralHooks(void) {
    TVPReferralBannerClass = TVPViewClass(@"_TtC18ReferAFriendModule28ReferAFriendBannerWidgetView");
    TVPReferralWrapper.cls = TVPViewClass(@"_TtC15WatchlistModule25WatchlistWidgetHeaderView");
    if (!TVPTableHeaderContainerClass || !TVPReferralBannerClass || !TVPReferralWrapper.cls) return;
    TVPReferralEnabled = TVPInstallVisibilityHooks(&TVPReferralWrapper, TVPIsMountedReferral) &&
                         TVPInstallSubviewHooks(TVPTableHeaderContainerClass, &TVPContainerSubviews, TVPRefreshReferralSubtree) &&
                         TVPInstallSubviewHooks(TVPWatchlistHeaderClass, &TVPHeaderSubviews, TVPRefreshReferralSubtree) &&
                         TVPInstallSubviewHooks(TVPReferralWrapper.cls, &TVPWidgetSubviews, TVPRefreshReferralSubtree) &&
                         TVPInstallTypedHook(TVPReferralWrapper.cls, UIView.class, @selector(sizeThatFits:),
                                             (IMP)TVPReferralFit, (IMP *)&TVPOriginalReferralFit);
}

@interface TVPFooterRegistration : NSObject
@property (nonatomic, weak) UITableView *table;
@property (nonatomic, weak) UIView *wrapper;
@property (nonatomic, weak) UIView *footer;
@end
@implementation TVPFooterRegistration
@end

static char TVPFooterRegistrationKey;
static CGSize (*TVPOriginalFooterFit)(UIView *, SEL, CGSize);
static CGSize (*TVPOriginalSaleFooterFit)(UIView *, SEL, CGSize);
static void (*TVPOriginalSetTableFooter)(UITableView *, SEL, UIView *);
static void (*TVPOriginalViewSetFrame)(UIView *, SEL, CGRect);
static void (*TVPOriginalWrapperDidAdd)(UIView *, SEL, UIView *);
static void (*TVPOriginalFooterDidMove)(UIView *, SEL);
static TVPSubviewHooks TVPFooterSubviews;

static UIView *TVPMountedFooterSale(TVPFooterRegistration *registration) {
    UIView *wrapper = registration.wrapper;
    UIView *footer = registration.footer;
    if (!TVPFooterEnabled || !wrapper || !footer || object_getClass(wrapper) != UIView.class ||
        object_getClass(footer) != TVPFooterClass || registration.table.tableFooterView != wrapper ||
        objc_getAssociatedObject(wrapper, &TVPFooterRegistrationKey) != registration ||
        objc_getAssociatedObject(footer, &TVPFooterRegistrationKey) != registration ||
        objc_getAssociatedObject(registration.table, &TVPFooterRegistrationKey) != registration ||
        TVPOnlyChild(wrapper) != footer) return nil;

    NSArray<UIView *> *children = footer.subviews;
    if (children.count != 2) return nil;
    UIView *first = children.firstObject, *last = children.lastObject;
    if (object_getClass(first) == TVPSaleFooter.cls && object_getClass(last) == TVPAddSymbolClass) return first;
    if (object_getClass(last) == TVPSaleFooter.cls && object_getClass(first) == TVPAddSymbolClass) return last;
    return nil;
}

static BOOL TVPIsMountedFooterSale(UIView *view) {
    TVPFooterRegistration *registration = objc_getAssociatedObject(view.superview, &TVPFooterRegistrationKey);
    return registration && TVPMountedFooterSale(registration) == view;
}

static void TVPUpdateFooterChildren(UIView *footer) {
    for (UIView *child in footer.subviews) TVPUpdateVisibility(&TVPSaleFooter, child);
}

static void TVPFooterSubviewsChanged(UIView *footer, UIView *removing) {
    if (!TVPFooterEnabled) return;
    if (removing) {
        UIView *sale = TVPMountedFooterSale(objc_getAssociatedObject(footer, &TVPFooterRegistrationKey));
        if (sale) TVPApplyVisibility(&TVPSaleFooter, sale, NO);
    } else {
        TVPUpdateFooterChildren(footer);
    }
}

static void TVPFooterDidMove(UIView *self, SEL selector) {
    TVPOriginalFooterDidMove(self, selector);
    if (TVPFooterEnabled && object_getClass(self) == TVPFooterClass) TVPUpdateFooterChildren(self);
}

static void TVPWrapperDidAdd(UIView *self, SEL selector, UIView *child) {
    TVPOriginalWrapperDidAdd(self, selector, child);
    if (TVPFooterEnabled && object_getClass(self) == UIView.class) {
        TVPFooterRegistration *registration = objc_getAssociatedObject(self, &TVPFooterRegistrationKey);
        if (registration && registration.wrapper == self) TVPUpdateFooterChildren(registration.footer);
    }
}

static void TVPSetTableFooter(UITableView *table, SEL selector, UIView *wrapper) {
    if (!TVPFooterEnabled) {
        TVPOriginalSetTableFooter(table, selector, wrapper);
        return;
    }
    TVPFooterRegistration *old = objc_getAssociatedObject(table, &TVPFooterRegistrationKey);
    UIView *footer = object_getClass(wrapper) == UIView.class ? TVPOnlyChild(wrapper) : nil;
    if (old && (old.wrapper != wrapper || old.footer != footer)) {
        UIView *oldFooter = old.footer;
        if (objc_getAssociatedObject(old.wrapper, &TVPFooterRegistrationKey) == old) {
            objc_setAssociatedObject(old.wrapper, &TVPFooterRegistrationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (objc_getAssociatedObject(oldFooter, &TVPFooterRegistrationKey) == old) {
            objc_setAssociatedObject(oldFooter, &TVPFooterRegistrationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(table, &TVPFooterRegistrationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        TVPUpdateFooterChildren(oldFooter);
    }
    if (object_getClass(footer) == TVPFooterClass) {
        TVPFooterRegistration *registration = objc_getAssociatedObject(wrapper, &TVPFooterRegistrationKey);
        if (!registration || registration.table != table || registration.footer != footer) {
            registration = [TVPFooterRegistration new];
            registration.table = table;
            registration.wrapper = wrapper;
            registration.footer = footer;
        }
        objc_setAssociatedObject(table, &TVPFooterRegistrationKey, registration, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(wrapper, &TVPFooterRegistrationKey, registration, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(footer, &TVPFooterRegistrationKey, registration, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    TVPOriginalSetTableFooter(table, selector, wrapper);
    if (object_getClass(footer) == TVPFooterClass) TVPUpdateFooterChildren(footer);
}

static CGSize TVPSaleFooterFit(UIView *self, SEL selector, CGSize size) {
    if (TVPUpdateVisibility(&TVPSaleFooter, self)) return CGSizeMake(size.width, 0);
    return TVPOriginalSaleFooterFit(self, selector, size);
}

static CGSize TVPFooterFit(UIView *self, SEL selector, CGSize size) {
    TVPFooterRegistration *registration = objc_getAssociatedObject(self, &TVPFooterRegistrationKey);
    UIView *sale = TVPMountedFooterSale(registration);
    if (sale && registration.footer == self) {
        TVPApplyVisibility(&TVPSaleFooter, sale, YES);
        return CGSizeMake(size.width, 80);
    }
    if (TVPFooterEnabled && object_getClass(self) == TVPFooterClass) TVPUpdateFooterChildren(self);
    return TVPOriginalFooterFit(self, selector, size);
}

static void TVPFooterSetFrame(UIView *self, SEL selector, CGRect frame) {
    // Build 7 writes 148 to both views independently of sizeThatFits:. Edit mode writes zero.
    if (TVPFooterEnabled && frame.size.height == 148) {
        TVPFooterRegistration *registration = objc_getAssociatedObject(self, &TVPFooterRegistrationKey);
        if (registration && (self == registration.wrapper || self == registration.footer)) {
            UIView *sale = TVPMountedFooterSale(registration);
            if (sale) {
                TVPApplyVisibility(&TVPSaleFooter, sale, YES);
                frame.size.height = 80;
            } else {
                TVPUpdateFooterChildren(registration.footer);
            }
        }
    }
    TVPOriginalViewSetFrame(self, selector, frame);
}

static void TVPInstallFooterHooks(void) {
    TVPFooterClass = TVPViewClass(@"_TtC15WatchlistModule19WatchlistFooterView");
    TVPSaleFooter.cls = TVPViewClass(@"_TtC15WatchlistModule28WatchlistPromoSaleFooterView");
    TVPAddSymbolClass = TVPViewClass(@"_TtC23TradingViewDesignSystem12ButtonCommon");
    if (!TVPFooterClass || !TVPSaleFooter.cls || !TVPAddSymbolClass) return;
    TVPFooterEnabled = TVPInstallVisibilityHooks(&TVPSaleFooter, TVPIsMountedFooterSale) &&
                       TVPInstallSubviewHooks(TVPFooterClass, &TVPFooterSubviews, TVPFooterSubviewsChanged) &&
                       TVPInstallTypedHook(TVPFooterClass, UIView.class, @selector(didMoveToSuperview),
                                           (IMP)TVPFooterDidMove, (IMP *)&TVPOriginalFooterDidMove) &&
                       TVPInstallTypedHook(TVPFooterClass, UIView.class, @selector(sizeThatFits:),
                                           (IMP)TVPFooterFit, (IMP *)&TVPOriginalFooterFit) &&
                       TVPInstallTypedHook(TVPSaleFooter.cls, UIView.class, @selector(sizeThatFits:),
                                           (IMP)TVPSaleFooterFit, (IMP *)&TVPOriginalSaleFooterFit) &&
                       TVPInstallTypedHook(UITableView.class, UITableView.class, @selector(setTableFooterView:),
                                           (IMP)TVPSetTableFooter, (IMP *)&TVPOriginalSetTableFooter) &&
                       TVPInstallTypedHook(UIView.class, UIView.class, @selector(didAddSubview:),
                                           (IMP)TVPWrapperDidAdd, (IMP *)&TVPOriginalWrapperDidAdd) &&
                       TVPInstallTypedHook(UIView.class, UIView.class, @selector(setFrame:),
                                           (IMP)TVPFooterSetFrame, (IMP *)&TVPOriginalViewSetFrame);
}

static NSURLSessionDataTask *(*TVPOriginalSearchDataTask)(NSURLSession *, SEL, NSURLRequest *);

static NSURLRequest *TVPOrganicSearchRequest(NSURLRequest *request) {
    static NSString *const prefix = @"https://symbol-search.tradingview.com/symbol_search/v3/?";
    NSString *url = request.URL.absoluteString;
    if (![url hasPrefix:prefix] ||
        ![request.HTTPMethod isEqualToString:@"GET"] || request.URL.fragment ||
        request.HTTPBody || request.HTTPBodyStream) return request;

    // Keep the wire encoding and order of every organic search parameter.
    NSArray<NSString *> *fields = [[url substringFromIndex:prefix.length] componentsSeparatedByString:@"&"];
    NSUInteger promoIndex = NSNotFound;
    for (NSUInteger i = 0; i < fields.count; i++) {
        NSString *field = fields[i];
        if ([field isEqualToString:@"promo=true"] && promoIndex == NSNotFound) {
            promoIndex = i;
        } else {
            NSRange equals = [field rangeOfString:@"="];
            NSString *name = equals.location == NSNotFound ? field : [field substringToIndex:equals.location];
            if ([name.stringByRemovingPercentEncoding isEqualToString:@"promo"]) return request;
        }
    }
    if (promoIndex == NSNotFound) return request;
    NSMutableArray<NSString *> *remaining = [fields mutableCopy];
    [remaining removeObjectAtIndex:promoIndex];
    NSString *replacement = remaining.count ? [prefix stringByAppendingString:[remaining componentsJoinedByString:@"&"]]
                                            : [prefix substringToIndex:prefix.length - 1];
    NSURL *newURL = [NSURL URLWithString:replacement];
    if (![newURL.absoluteString isEqualToString:replacement]) return request;
    NSMutableURLRequest *copy = [request mutableCopy];
    copy.URL = newURL;
    return copy;
}

static NSURLSessionDataTask *TVPSearchDataTask(NSURLSession *self, SEL selector, NSURLRequest *request) {
    return TVPOriginalSearchDataTask(self, selector, TVPOrganicSearchRequest(request));
}

@protocol TVPRemoteConfigValue <NSObject>
- (instancetype)initWithData:(NSData *)data source:(NSInteger)source;
@end

static Class TVPRemoteConfigClass, TVPRemoteConfigValueClass;
static id (*TVPOriginalConfigValueForKey)(id, SEL, NSString *);

static id TVPConfigValueForKey(id self, SEL selector, NSString *key) {
    id value = TVPOriginalConfigValueForKey(self, selector, key);
    if (object_getClass(self) == TVPRemoteConfigClass && [@"upgrade_button_enabled" isEqual:key]) {
        // FIRRemoteConfigSourceStatic is 2. The SDK decodes boolValue from the UTF-8 string.
        NSData *data = [@"false" dataUsingEncoding:NSUTF8StringEncoding];
        id replacement = [(id<TVPRemoteConfigValue>)[TVPRemoteConfigValueClass alloc] initWithData:data source:2];
        if (replacement) return replacement;
    }
    return value;
}

static void TVPInstallUpgradeSlotHook(void) {
    TVPRemoteConfigClass = objc_lookUpClass("FIRRemoteConfig");
    TVPRemoteConfigValueClass = objc_lookUpClass("FIRRemoteConfigValue");
    SEL selector = sel_registerName("configValueForKey:");
    Method lookup = class_getInstanceMethod(TVPRemoteConfigClass, selector);
    Method init = class_getInstanceMethod(TVPRemoteConfigValueClass, @selector(initWithData:source:));
    if (!lookup || strcmp(method_getTypeEncoding(lookup), "@24@0:8@16") ||
        !init || strcmp(method_getTypeEncoding(init), "@32@0:8@16q24")) {
        os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] missing or incompatible Remote Config upgrade slot methods");
        return;
    }
    TVPInstallTypedHook(TVPRemoteConfigClass, TVPRemoteConfigClass, selector,
                        (IMP)TVPConfigValueForKey, (IMP *)&TVPOriginalConfigValueForKey);
}

static NSString *const TVPFirebaseAnalyticsEnabled = @"TVPFirebaseAnalyticsEnabled";
static NSString *const TVPSnowplowEnabled = @"TVPSnowplowEnabled";
static NSString *const TVPFirebasePerformanceEnabled = @"TVPFirebasePerformanceEnabled";
static NSString *const TVPCrashlyticsEnabled = @"TVPCrashlyticsEnabled";
static NSDictionary<NSString *, NSNumber *> *TVPPrivacyDefaults;

static BOOL TVPPrivacyEnabled(NSString *preference) {
    id value = [TVPStandardDefaults objectForKey:preference];
    return [value isKindOfClass:NSNumber.class] ? [value boolValue] : TVPPrivacyDefaults[preference].boolValue;
}

// Only the startup installer writes this count. A changed SDK must not terminate the app.
static unsigned TVPPrivacyInstallFailures;

static Class TVPPrivacyClass(const char *name) {
    Class cls = objc_lookUpClass(name);
    if (!cls && strncmp(name, "_TtC", 4) == 0) cls = NSClassFromString([NSString stringWithUTF8String:name]);
    if (!cls) os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] missing privacy class %{public}s", name);
    return cls;
}

static BOOL TVPPrivacyMethodMatches(Class cls, SEL selector, const char *encoding) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    const char *actual = method ? method_getTypeEncoding(method) : NULL;
    if (actual && strcmp(actual, encoding) == 0) return YES;
    ++TVPPrivacyInstallFailures;
    os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] privacy method %{public}s on %{public}s expected %{public}s, found %{public}s",
                 sel_getName(selector), cls ? class_getName(cls) : "(missing class)", encoding, actual ?: "(missing method)");
    return NO;
}

static BOOL TVPInstallPrivacyHook(Class cls, SEL selector, const char *encoding, IMP replacement, IMP *original) {
    if (!TVPPrivacyMethodMatches(cls, selector, encoding)) return NO;
    *original = method_getImplementation(class_getInstanceMethod(cls, selector));
    if (TVPInstallMessageHook(cls, selector, replacement, original)) return YES;
    ++TVPPrivacyInstallFailures;
    os_log_error(OS_LOG_DEFAULT, "[TradingViewPlus] failed privacy hook %{public}s on %{public}s",
                 sel_getName(selector), class_getName(cls));
    return NO;
}

static void TVPGateCollectionRead(Class cls, SEL selector, NSString *preference) {
    __block BOOL (*original)(id, SEL) = NULL;
    IMP gate = imp_implementationWithBlock(^BOOL(id self) {
        return TVPPrivacyEnabled(preference) && original(self, selector);
    });
    TVPInstallPrivacyHook(cls, selector, "B16@0:8", gate, (IMP *)&original);
}

static BOOL TVPGateCollectionWrite(Class cls, SEL selector, NSString *preference) {
    __block void (*original)(id, SEL, BOOL) = NULL;
    IMP gate = imp_implementationWithBlock(^(id self, BOOL enabled) {
        original(self, selector, enabled && TVPPrivacyEnabled(preference));
    });
    return TVPInstallPrivacyHook(cls, selector, "v20@0:8B16", gate, (IMP *)&original);
}

typedef struct {
    Class cls;
    SEL singleton;
    SEL setter;
    SEL instrumentationSetter;
    BOOL applied;
    BOOL enabled;
} TVPFirebaseControl;

static TVPFirebaseControl TVPAnalytics, TVPCrashlytics, TVPPerformance;
static Class TVPFirebaseApp;
static SEL TVPConfiguredSelector;
static BOOL TVPFirebaseReady; // Accessed on the main queue after configure returns.

static void TVPInstallFirebaseControl(TVPFirebaseControl *control, NSString *preference, const char *className,
                                      const char *singletonName, const char *setterName, const char *instrumentationName) {
    Class cls = TVPPrivacyClass(className);
    Class meta = object_getClass(cls);
    if (singletonName) {
        control->singleton = sel_registerName(singletonName);
        if (!TVPPrivacyMethodMatches(meta, control->singleton, "@16@0:8")) return;
    }
    control->setter = sel_registerName(setterName);
    if (!TVPGateCollectionWrite(singletonName ? cls : meta, control->setter, preference)) return;
    if (instrumentationName) {
        control->instrumentationSetter = sel_registerName(instrumentationName);
        if (!TVPGateCollectionWrite(cls, control->instrumentationSetter, preference)) return;
    }
    control->cls = cls;
}

static void TVPApplyFirebaseControl(TVPFirebaseControl *control, BOOL enabled, BOOL force) {
    if (!control->cls || (!force && control->applied && enabled == control->enabled)) return;
    id target = control->cls;
    if (control->singleton) target = ((id (*)(id, SEL))objc_msgSend)(target, control->singleton);
    if (!target) return;
    void (*setEnabled)(id, SEL, BOOL) = (void (*)(id, SEL, BOOL))objc_msgSend;
    if (control->instrumentationSetter) setEnabled(target, control->instrumentationSetter, enabled);
    setEnabled(target, control->setter, enabled);
    control->applied = YES;
    control->enabled = enabled;
}

static BOOL TVPDefaultFirebaseConfigured(void) {
    return TVPFirebaseApp && ((BOOL (*)(id, SEL))objc_msgSend)(TVPFirebaseApp, TVPConfiguredSelector);
}

static void TVPRefreshFirebase(BOOL configurationFinished) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (configurationFinished) TVPFirebaseReady = YES;
        if (!TVPFirebaseReady || !TVPDefaultFirebaseConfigured()) return;
        TVPApplyFirebaseControl(&TVPAnalytics, TVPPrivacyEnabled(TVPFirebaseAnalyticsEnabled), configurationFinished);
        TVPApplyFirebaseControl(&TVPCrashlytics, TVPPrivacyEnabled(TVPCrashlyticsEnabled), configurationFinished);
        TVPApplyFirebaseControl(&TVPPerformance, TVPPrivacyEnabled(TVPFirebasePerformanceEnabled), configurationFinished);
    });
}

@interface TVPPrivacyDefaultsObserver : NSObject
@end

@implementation TVPPrivacyDefaultsObserver
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object == TVPStandardDefaults) {
        TVPRefreshFirebase(NO);
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}
@end

static void TVPInstallFirebasePrivacy(void) {
    TVPInstallFirebaseControl(&TVPAnalytics, TVPFirebaseAnalyticsEnabled, "FIRAnalytics", NULL,
                              "setAnalyticsCollectionEnabled:", NULL);
    TVPInstallFirebaseControl(&TVPCrashlytics, TVPCrashlyticsEnabled, "FIRCrashlytics", "crashlytics",
                              "setCrashlyticsCollectionEnabled:", NULL);
    TVPInstallFirebaseControl(&TVPPerformance, TVPFirebasePerformanceEnabled, "FIRPerformance", "sharedInstance",
                              "setDataCollectionEnabled:", "setInstrumentationEnabled:");

    // The persisted Analytics override is read during initialization, before the public setter is safe.
    Class measurement = TVPPrivacyClass("APMMeasurement");
    TVPGateCollectionRead(measurement, sel_registerName("shouldEnableMeasurement"), TVPFirebaseAnalyticsEnabled);
    TVPGateCollectionWrite(measurement, sel_registerName("setEnabledOnWorkerQueue:"), TVPFirebaseAnalyticsEnabled);
    SEL setAnalytics = sel_registerName("setAnalyticsEnabled:persistSetting:");
    __block void (*originalSetAnalytics)(id, SEL, BOOL, BOOL) = NULL;
    IMP analyticsGate = imp_implementationWithBlock(^(id self, BOOL enabled, BOOL persist) {
        originalSetAnalytics(self, setAnalytics, enabled && TVPPrivacyEnabled(TVPFirebaseAnalyticsEnabled), persist);
    });
    TVPInstallPrivacyHook(object_getClass(TVPPrivacyClass("APMAnalytics")), setAnalytics, "v24@0:8B16B20",
                          analyticsGate, (IMP *)&originalSetAnalytics);

    // Crashlytics evaluates its own arbiter while FIRApp creates eager components.
    SEL allowReports = sel_registerName("isCrashlyticsCollectionEnabledWithApp:withAppInfo:");
    __block BOOL (*originalAllowReports)(id, SEL, id, id) = NULL;
    IMP crashGate = imp_implementationWithBlock(^BOOL(id self, id app, id info) {
        return TVPPrivacyEnabled(TVPCrashlyticsEnabled) && originalAllowReports(self, allowReports, app, info);
    });
    TVPInstallPrivacyHook(object_getClass(TVPPrivacyClass("FIRCLSDataCollectionArbiter")), allowReports,
                          "B32@0:8@16@24", crashGate, (IMP *)&originalAllowReports);
    Class performanceConfig = TVPPrivacyClass("FPRConfigurations");
    TVPGateCollectionRead(performanceConfig, sel_registerName("isDataCollectionEnabled"), TVPFirebasePerformanceEnabled);
    TVPGateCollectionRead(performanceConfig, sel_registerName("isInstrumentationEnabled"), TVPFirebasePerformanceEnabled);

    Class appClass = TVPPrivacyClass("FIRApp");
    TVPConfiguredSelector = sel_registerName("isDefaultAppConfigured");
    if (!TVPPrivacyMethodMatches(object_getClass(appClass), TVPConfiguredSelector, "B16@0:8")) return;
    TVPFirebaseApp = appClass;
    SEL configure = sel_registerName("configureWithName:options:");
    __block void (*originalConfigure)(id, SEL, id, id) = NULL;
    IMP afterConfigure = imp_implementationWithBlock(^(id self, id name, id options) {
        originalConfigure(self, configure, name, options);
        if ([name isEqual:@"__FIRAPP_DEFAULT"] && TVPDefaultFirebaseConfigured()) TVPRefreshFirebase(YES);
    });
    TVPInstallPrivacyHook(object_getClass(appClass), configure, "v32@0:8@16@24", afterConfigure, (IMP *)&originalConfigure);
    if (TVPDefaultFirebaseConfigured()) TVPRefreshFirebase(YES);
    // Settings.app writes from a different process. Observe those keys for the lifetime of the tweak.
    static TVPPrivacyDefaultsObserver *observer;
    observer = [TVPPrivacyDefaultsObserver new];
    for (NSString *key in @[TVPFirebaseAnalyticsEnabled, TVPCrashlyticsEnabled, TVPFirebasePerformanceEnabled]) {
        [TVPStandardDefaults addObserver:observer forKeyPath:key options:0 context:NULL];
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
        TVPRefreshFirebase(NO);
    }];
}

static void TVPInstallSnowplowPrivacy(void) {
    SEL track = sel_registerName("track:");
    for (NSString *name in @[@"_TtC15SnowplowTracker26TrackerControllerIQWrapper",
                             @"_TtC15SnowplowTracker21TrackerControllerImpl"]) {
        __block id (*originalTrack)(id, SEL, id) = NULL;
        IMP gate = imp_implementationWithBlock(^id(id tracker, id event) {
            // Snowplow 6 returns an event UUID even when tracking is paused.
            return TVPPrivacyEnabled(TVPSnowplowEnabled) ? originalTrack(tracker, track, event) : NSUUID.UUID;
        });
        TVPInstallPrivacyHook(TVPPrivacyClass(name.UTF8String), track, "@24@0:8@16", gate, (IMP *)&originalTrack);
    }

    SEL add = sel_registerName("addEvent:");
    SEL batch = sel_registerName("emittableEventsWithQueryLimit:");
    Class storeClass = TVPPrivacyClass("_TtC15SnowplowTracker16SQLiteEventStore");
    __block void (*originalAdd)(id, SEL, id) = NULL;
    IMP addGate = imp_implementationWithBlock(^(id store, id event) {
        if (TVPPrivacyEnabled(TVPSnowplowEnabled)) originalAdd(store, add, event);
    });
    TVPInstallPrivacyHook(storeClass, add, "v24@0:8@16", addGate, (IMP *)&originalAdd);
    __block NSArray *(*originalBatch)(id, SEL, NSUInteger) = NULL;
    IMP batchGate = imp_implementationWithBlock(^NSArray *(id store, NSUInteger limit) {
        return TVPPrivacyEnabled(TVPSnowplowEnabled) ? originalBatch(store, batch, limit) : @[];
    });
    TVPInstallPrivacyHook(storeClass, batch, "@24@0:8Q16", batchGate, (IMP *)&originalBatch);

    // Cover a batch already obtained by the emitter when its preference changes.
    SEL send = sel_registerName("sendRequests:");
    __block NSArray *(*originalSend)(id, SEL, NSArray *) = NULL;
    IMP sendGate = imp_implementationWithBlock(^NSArray *(id connection, NSArray *requests) {
        return TVPPrivacyEnabled(TVPSnowplowEnabled) ? originalSend(connection, send, requests) : @[];
    });
    TVPInstallPrivacyHook(TVPPrivacyClass("SPDefaultNetworkConnection"), send, "@24@0:8@16",
                          sendGate, (IMP *)&originalSend);
}

static void TVPInstallPrivacy(void) {
    TVPPrivacyDefaults = @{TVPFirebaseAnalyticsEnabled: @NO, TVPSnowplowEnabled: @NO,
                           TVPFirebasePerformanceEnabled: @NO, TVPCrashlyticsEnabled: @YES};
    [TVPStandardDefaults registerDefaults:TVPPrivacyDefaults];
    TVPInstallFirebasePrivacy();
    TVPInstallSnowplowPrivacy();
    if (TVPPrivacyInstallFailures) {
        os_log_fault(OS_LOG_DEFAULT, "[TradingViewPlus] %u privacy installation checks failed; affected Settings switches may be ineffective",
                     TVPPrivacyInstallFailures);
    }
}
#endif

__attribute__((constructor)) static void TVPLoad(void) {
    TVPChartControllerClass = NSClassFromString(@"_TtC9JSAPICore21UserContentController");
    BOOL chartHookInstalled = TVPInstallMessageHook(TVPChartControllerClass,
                                                    @selector(addUserScript:),
                                                    (IMP)TVPAddUserScript,
                                                    (IMP *)&TVPOriginalAddUserScript);
    if (chartHookInstalled) dispatch_async(dispatch_get_main_queue(), ^{ TVPPrepareChartRules(); });
#if TARGET_OS_IPHONE
    TVPStandardDefaults = NSUserDefaults.standardUserDefaults;
    TVPInstallTypedHook(object_getClass(TVPStandardDefaults), NSUserDefaults.class, @selector(objectForKey:),
                        (IMP)TVPLaunchPromoPreference, (IMP *)&TVPOriginalDefaultsObject);
    TVPInstallPrivacy();
    BOOL presentationHookInstalled = TVPInstallMessageHook(UIViewController.class,
                                                           @selector(presentViewController:animated:completion:),
                                                           (IMP)TVPPresent,
                                                           (IMP *)&TVPOriginalPresent);
    TVPInstallWatchlistCampaignHooks();
    TVPInstallUpgradeSlotHook();
    TVPInstallMenuHooks();
    TVPInstallReferralHooks();
    TVPInstallFooterHooks();
    TVPInstallTypedHook(NSURLSession.class, NSURLSession.class, @selector(dataTaskWithRequest:),
                        (IMP)TVPSearchDataTask, (IMP *)&TVPOriginalSearchDataTask);
#else
    BOOL presentationHookInstalled = NO;
#endif
    os_log(OS_LOG_DEFAULT,
           "[TradingViewPlus] loaded (chart hook: %d, promotion hook: %d)",
           chartHookInstalled,
           presentationHookInstalled);
}
