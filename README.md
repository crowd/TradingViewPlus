<h1 align="center">TradingViewPlus</h1>

<p align="center">
  <b>An unofficial, jailed iOS tweak for TradingView 2.144.1 (build 7).</b><br>
  It removes the identified chart ad paths, seasonal and native promotions, and promoted search placements,
  and adds independent switches for the app's native analytics SDKs.
</p>

<p align="center">
  <a href="#verification"><img alt="Status: host-tested, not device-verified" src="https://img.shields.io/badge/status-host--tested%2C%20not%20device--verified-d97706?style=flat-square"></a>
  <a href="#requirements"><img alt="Target: TradingView 2.144.1 (7)" src="https://img.shields.io/badge/target-TradingView%202.144.1%20%287%29-1f2937?style=flat-square"></a>
  <a href="#requirements"><img alt="iOS 17.0+ on arm64" src="https://img.shields.io/badge/iOS-17.0%2B%20%C2%B7%20arm64-000000?style=flat-square&amp;logo=apple&amp;logoColor=white"></a>
  <a href="#signing-and-installation"><img alt="Install: jailed, no jailbreak" src="https://img.shields.io/badge/install-jailed%20%28no%20jailbreak%29-2563eb?style=flat-square"></a>
  <a href="#dependencies-and-licenses"><img alt="Hooks: ElleKit pinned at 1017a0d" src="https://img.shields.io/badge/hooks-ElleKit%20%401017a0d-7c3aed?style=flat-square"></a>
  <a href="#how-it-works"><img alt="Language: Objective-C" src="https://img.shields.io/badge/language-Objective--C-438eff?style=flat-square"></a>
  <a href="#build-and-releases"><img alt="Build and release: dylib and ElleKit" src="https://img.shields.io/badge/build%20%26%20release-dylib%20%2B%20ElleKit-2563eb?style=flat-square&amp;logo=githubactions&amp;logoColor=white"></a>
</p>

<p align="center">
  <a href="#what-it-covers">Coverage</a> ·
  <a href="#limitations">Limitations</a> ·
  <a href="#build">Build</a> ·
  <a href="#signing-and-installation">Install</a> ·
  <a href="#settings">Settings</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#verification">Verification</a> ·
  <a href="#responsible-use-and-ip-notice">Responsible use</a>
</p>

> [!IMPORTANT]
> - **Unofficial.** Not affiliated with or endorsed by TradingView.
> - **One build only.** `build.sh` refuses anything except `com.tradingview.tradingviewapp` 2.144.1 (7).
> - **Host-tested.** A provisioned device was used for an early smoke test, but the current snapshot has not been device-verified.
> - **No app is distributed here, and nothing is unlocked.** You bring your own decrypted IPA. Paid features stay exactly as your account has them.

## What it covers

Coverage is the list below and nothing more. This is not a general ad blocker. Hooks match exact classes, keys, and URLs, so purchase screens, ordinary paywalls, and unrelated views pass through unchanged.

| Area | Covered surfaces | Mechanism |
|---|---|---|
| [Chart](#chart) | Google ad requests, the chart ad slot, competition and contest promos | Content rules, pinned feature flags, CSS |
| [Fullscreen promotions](#fullscreen-promotions) | Black Friday / Cyber Monday sale screen, fullscreen Early Bird promo | Launch gate plus presentation backstop |
| [Watchlist, menu, navigation](#watchlist-menu-and-navigation) | Campaign headers, referral banner, sale footer, menu promo cards, upgrade pill | View hooks and one Remote Config key |
| [Symbol search](#symbol-search) | Promoted placements | Request filter |
| [Privacy](#privacy-switches) | Firebase Analytics, Snowplow, Firebase Performance, Crashlytics uploads | SDK gates behind four Settings switches |

### Chart

The chart is web content in a `WKWebView`. When the app adds its chart bootstrap script, the tweak attaches a rule list and one document-start script to that same content controller and to no other.

| Layer | Behaviour |
|---|---|
| Network rules | A `WKContentRuleList` named `TradingViewPlus.ChartAdHosts.v1` blocks requests to `doubleclick.net`, `googlesyndication.com`, and `googletagservices.com`, including subdomains. It is prepared at launch and compiled asynchronously. If WebKit's rule store fails, it is retried twice on a timer and again when a later chart loads. |
| Cold-start guard | If the first chart opens before the rules are ready, the Google Publisher Tag loader (`securepubads.g.doubleclick.net/tag/js/gpt.js`) is intercepted at insertion and reported to the page as a failed load. |
| Feature flags | Eleven chart toggles are pinned to `-1` (forced off, ahead of account and local overrides) with no-op setters, and re-applied if the page replaces the toggle object: `mobile-ads-ios`, `enable_ad_block_detect`, `review_popup_on_chart`, and the eight `paper_competition_*` and `paper_community_contests_*` promo flags. The page's local override for `mobile-ads-ios` is also set to off. |
| CSS fallback | `#charting-ad` is hidden. |

### Fullscreen promotions

| Path | Behaviour |
|---|---|
| Launch gate | Before scheduling the Black Friday / Cyber Monday sale screen or the fullscreen Early Bird promo, the app reads display-history keys from its standard defaults: `fullscreenEarlyBirdPromoLastDisplayedLaunchCount` and the dated `mobile_black_friday…` / `mobile_cyber_monday…` keys. Those reads are answered as already shown. |
| Presentation backstop | If one is presented anyway, as the app's navigation wrapper holding only `BlackFridaySaleViewController` or `FullscreenPromoViewController`, it is presented hidden and unanimated, then dismissed at once so the app's own teardown runs and the caller's completion fires once. A directly presented `FullscreenPromoViewController` is suppressed. |
| Left alone | Purchase and plan screens, feature paywalls, mixed navigation stacks, and every other modal are forwarded unchanged. |

### Watchlist, menu, and navigation

| Surface | Matched on | Result |
|---|---|---|
| Watchlist campaign headers | `WatchlistPromoSalesHeaderView`, `WatchlistPromotionalOfferHeaderView`, `WatchlistPrePromoHeaderView`, `WatchlistYearResultsHeaderView` | Hidden, zero height, outer container collapsed |
| Watchlist referral banner | `WatchlistWidgetHeaderView` hosting `ReferAFriendBannerWidgetView` | Hidden, zero height |
| Watchlist sale footer | `WatchlistPromoSaleFooterView` | Hidden; the footer shrinks to the Add-symbol button |
| Menu header cards | `BlackFridayBannerView`, `PromotionalOfferBannerView`, `MenuSubscriptionCardView` | Hidden while mounted in the menu header |
| Navigation upgrade pill | Remote Config key `upgrade_button_enabled` | Forced to `false` |

The navigation pill is removed wholesale: its seasonal sale variant and its plain Upgrade variant sit behind the same key. The ordinary subscription entry in the menu and the app's feature paywalls are not modified.

### Symbol search

Search requests to `symbol-search.tradingview.com/symbol_search/v3/` carry a `promo=true` parameter. For plain `GET` requests with exactly one such parameter, the tweak removes it and leaves every other parameter in place, in order and with its original encoding. The aim is organic results only; how the server responds is [not yet verified](#limitations).

### Privacy switches

Four switches under iOS Settings control the app's native SDKs. Each one gates its SDK at the SDK's own decision points. Nothing here blocks network traffic wholesale.

| Switch | Preference key | Default | When off |
|---|---|:---:|---|
| Firebase Analytics | `TVPFirebaseAnalyticsEnabled` | **Off** | Measurement stays disabled from SDK start; enable calls are clamped. |
| Snowplow (native app events) | `TVPSnowplowEnabled` | **Off** | New events are dropped; stored events are not sent. |
| Firebase Performance | `TVPFirebasePerformanceEnabled` | **Off** | No trace collection and no automatic instrumentation. |
| Automatic Crashlytics uploads | `TVPCrashlyticsEnabled` | **On** | Uploads are deferred; reports stay on the device. |

- **Independent.** Each switch gates only its own SDK. Turning analytics off never turns crash reporting off.
- **Strict values.** Only boolean or numeric values are honoured. A missing or malformed value falls back to the default above.
- **Live changes.** The Firebase switches are re-applied when the app returns to the foreground and when their keys change. Snowplow is checked at every event. Instrumentation that Firebase Performance installed earlier in a session may stay in place until the next launch, so relaunch after switching it off.
- **Off is not erase.** Snowplow events stored before switching off, and crash reports held while uploads are off, can be sent after you switch back on. A request already in flight may complete.
- **Firebase Sessions** can send session-start events only while Crashlytics uploads or Firebase Performance is on.
- **Startup defaults.** The build also sets `FIREBASE_ANALYTICS_COLLECTION_ENABLED` and `firebase_performance_collection_enabled` to `NO` in `Info.plist`.

## Limitations

**Not covered**

- **Notification Inbox offers remain.** Promotional offers delivered to the in-app Notification Inbox are left alone on purpose. Removing rows could leave a wrong unread badge or hide a real notification.
- **Web, OpenTelemetry, and extension telemetry are outside the privacy switches.** That includes analytics that run inside the chart and other in-app web pages (the chart page ships its own web Snowplow tracker, separate from the native one), TradingView's own OpenTelemetry metrics, and anything sent by the notification and widget extensions. The library is loaded into the main app only.
- **Other Firebase services** such as Remote Config, Messaging, and Installations are not controlled.
- **Everything not listed under coverage**, including other in-app web views, marketing push notifications, featured broker cards, and app-update or billing notices.

**Purchases and entitlements**

- **No entitlement changes.** Plans and paid features are decided by StoreKit and TradingView's servers. Nothing here unlocks, emulates, or bypasses them. Hiding the upgrade pill removes an entry point, not the purchase screens.
- **StoreKit in a re-signed build.** Purchases and restores may not work in a build signed by a different team. This is unverified. Manage your plan through official channels.

**Unverified or build-specific**

- **No full physical-device validation yet.** An early user-launched build exposed a missed fullscreen sale and led to the navigation-wrapper backstop. The Settings pane, live ad and promotion behaviour, and real SDK traffic still need confirming for this snapshot.
- **Build-locked.** Class names, selectors, and layout constants (for example the 148 pt to 80 pt watchlist footer) come from 2.144.1 (7). Any other build needs fresh analysis.
- **Chart cold start.** Until WebKit finishes compiling the rules, only the one observed ad loader URL is intercepted.
- **Hidden, not removed.** Watchlist and menu promotions are hidden and collapsed. The app may still count them as displayed.
- **Symbol search.** How the server responds to a request without `promo=true` is unverified.
- **Upgrade pill.** A feature snapshot cached before the override may keep the pill until it refreshes.
- **Modal backstop.** It triggers the app's teardown, but what the app's pending-flow queue does after a forced dismissal is unverified.
- **iPad and split layouts** were not analysed.

## Requirements

- macOS with Xcode and the iOS SDK (last built with Xcode 26.5). `git`, `python3`, `zip`, and `unzip` must be on the path.
- Network access for the first build, which fetches the two pinned dependencies.
- A **decrypted** IPA of TradingView **2.144.1 (7)**, bundle ID `com.tradingview.tradingviewapp`, that you obtained yourself. Encrypted binaries and every other version are rejected.
- To install: your own Apple signing identity and provisioning profile, and an arm64 device on iOS 17.0 or later.

## Build

```bash
git clone https://github.com/crowd/TradingViewPlus.git
cd TradingViewPlus
./build.sh /path/to/your-decrypted-tradingview-2.144.1.ipa
```

An optional second argument sets the output path. The default is `dist/TradingViewPlus-2.144.1-adhoc.ipa`.

What the script does:

1. Fetches ElleKit and insert_dylib at their pinned commits and builds them: `libellekit.dylib` for iOS arm64, `insert_dylib` for the host.
2. Compiles `Sources/TradingViewPlus.m` into `TradingViewPlus.dylib` with `-Wall -Wextra -Werror`.
3. Unpacks your IPA and checks the bundle ID, version, and build number.
4. Sets the two Firebase startup defaults in `Info.plist`, adds the Privacy pane to `Settings.bundle` while keeping the original Licenses pane, and sets the display name to "TradingView+".
5. Confirms the executable is thin arm64, decrypted, and has room for one more load command, then adds `LC_LOAD_DYLIB @rpath/TradingViewPlus.dylib`.
6. Ad-hoc signs every dylib, framework, extension, and the app with their existing entitlements, validates the result with `dyld_info`, `otool`, and `codesign --verify --deep --strict`, and prints the SHA-256 of the output.

## Signing and installation

- `build.sh` only ad-hoc signs (`codesign --sign -`). A stock device will not install that output as is.
- Re-sign every piece of nested code with your own identity and a matching profile, using the tool you prefer: `TradingViewPlus.dylib`, `libellekit.dylib`, the app's embedded frameworks, its three extensions (notification service, watchlist widget, widget intents), and the app itself.
- The app's entitlements include push notifications, Sign in with Apple, associated domains, app groups, and shared keychain groups. A different team usually cannot reproduce them, so features that depend on them may not work. This is unverified.
- iOS generally refuses to install a build from a different team over an existing install with the same bundle ID.
- No install path has been confirmed on a physical device yet. See [Verification](#verification).

## Settings

After installing, open **Settings → TradingView+ → Privacy**. On iOS 18 and later, app settings sit under **Apps**.

```text
Settings
└─ TradingView+
   ├─ Licenses                               original pane, unchanged
   └─ Privacy
      ├─ Native usage and performance
      │  ├─ Firebase Analytics               off by default
      │  ├─ Snowplow (native app events)     off by default
      │  └─ Firebase Performance             off by default
      └─ Crash reports
         └─ Automatic Crashlytics uploads    on by default
```

The pane's footers state the same scope limits as this README.

## How it works

```mermaid
flowchart LR
    ipa["Your decrypted IPA<br/>2.144.1 (7)"] --> build["build.sh"]
    ek["ElleKit<br/>pinned commit"] --> build
    src["TradingViewPlus.m<br/>Privacy pane plist"] --> build
    build --> out["Ad-hoc signed IPA<br/>local output"]
    out -.->|"you re-sign"| app["App launch"]
    app --> ctor["dyld loads TradingViewPlus.dylib<br/>constructor runs before main"]
    ctor --> hooks["Objective-C message hooks<br/>through ElleKit MSHookMessageEx"]
```

- **Message hooks only.** Every hook goes through ElleKit's `MSHookMessageEx`, which swaps Objective-C method implementations at runtime. There are no inline function hooks and no patches to the app's code. The executable gains one load command and a new signature, nothing else, which is why the approach is expected to work without a jailbreak.
- **Checked, fail-soft installs.** A hook is installed only if its class and method exist, and all but the chart-script and presentation hooks also require the expected type encoding. A failed check is logged and that feature is skipped; nothing is fatal. Privacy hooks log the expected and actual signatures, plus one summary fault if any check failed.
- **Narrow matching.** Exact class identity, mounted-hierarchy checks, and exact keys and URLs keep unrelated UI and requests untouched. A few hooks sit on process-wide methods such as `-[UIView setFrame:]` and `-[NSURLSession dataTaskWithRequest:]`; they filter first and forward everything else unchanged.
- **Live preferences.** Privacy gates read the stored preference on every call.

| Group | Hooked on | Guard |
|---|---|---|
| Chart script and rules | `JSAPICore.UserContentController addUserScript:` | Exact class and the chart bootstrap script |
| Launch gate | `NSUserDefaults objectForKey:` | Standard defaults and exact display-history keys |
| Modal backstop | `UIViewController presentViewController:animated:completion:` | Exact wrapper class with a single promo child |
| Watchlist and menu views | `sizeThatFits:`, `setFrame:`, `setHidden:`, `layoutSubviews`, subview and table-footer callbacks | Exact Swift classes in the expected hierarchy |
| Upgrade pill | `FIRRemoteConfig configValueForKey:` | The `upgrade_button_enabled` key only |
| Symbol search | `NSURLSession dataTaskWithRequest:` | Exact URL prefix, `GET`, one literal `promo=true` |
| Privacy gates | 16 Firebase, Google App Measurement, and Snowplow methods | Class, selector, and exact type encoding, for these and three accessors the tweak calls |

```text
Sources/TradingViewPlus.m               the tweak: one Objective-C file, one constructor
Sources/TradingViewPlusPrivacy.plist    the Settings pane
build.sh                                fetch, build, inject, ad-hoc sign, validate
vendor/ElleKit/                         fetched at the pinned commit
tools/                                  insert_dylib source and host binary
build/  dist/                           local outputs; never commit these
```

## Verification

All testing so far ran on a Mac. Nothing has run inside the real app on a device.

| Check | Method | Result |
|---|---|---|
| Hook targets exist in 2.144.1 (7) | Static read of the app binary's Objective-C metadata: class, selector, type encoding | All 19 privacy method signatures and both Remote Config methods match |
| Ad and promotion logic | Mac Catalyst harness built from the real tweak source and ElleKit's hook, with stand-in views named after the app's classes | 138 regression checks pass |
| Focused suites | Modal backstop, WebKit rule list, year-results header, navigation key, and chart flags run in JavaScriptCore against the page's captured flag evaluator | 51, 42, 21, and 17 checks and 248 assertions pass |
| Privacy logic | Same approach with Firebase stand-ins: every Firebase switch combination at cold start, stale SDK state, live changes, malformed values, writes from another process | 168 regression checks and an 810-check cold-start matrix pass |
| Snowplow | The real Snowplow 6.0.1 SDK built from source, with a loopback collector | 36 checks pass; no event from an "off" phase reached the collector |
| Build | iOS arm64 compile and link with warnings as errors; `Info.plist` and Settings changes compared against the original resources | Pass |
| Physical device | Early user smoke test exposed a missed sale path and was fixed; full on-device validation | **Open** |

> [!NOTE]
> The harnesses were disposable and are not part of this repository. Firebase behaviour was exercised against stand-ins modelled on the app binary, not against the real Firebase SDK.

## Build and releases

The [Build & Release workflow](https://github.com/crowd/TradingViewPlus/actions/workflows/build.yml) compiles `TradingViewPlus.dylib` and the pinned `libellekit.dylib`, validates both Mach-O files, and packages them with ElleKit's license text. Pushes to `main` and pull requests upload that zip as a workflow artifact. A manual workflow run can also publish it to [GitHub Releases](https://github.com/crowd/TradingViewPlus/releases).

The artifact is a build of this repository's code and ElleKit only. It is not an app download. It contains no TradingView binary, IPA, or asset, and it is not signed for installation. The local `build.sh` flow compiles the same sources rather than downloading the artifact.

### Release versioning

Releases are created manually through the workflow's `release` input. The first release is **`v1.0.0`**. After that, the highest existing semantic-version tag is incremented using the selected bump:

| Bump | Meaning | Example |
|---|---|---|
| `patch` | Small fixes and maintenance: increment the last component | `1.2.1 → 1.2.2` |
| `minor` | Moderate updates: increment the middle component and reset patch to zero | `1.2.1 → 1.3.0` |
| `major` | Big updates: increment the first component and reset minor and patch to zero | `1.2.1 → 2.0.0` |

The workflow uses `scripts/next-version.py` for this calculation. If no releases exist, it starts at `1.0.0` regardless of the selected bump.

## Responsible use and IP notice

- This is an independent, unofficial project. It is not affiliated with, endorsed by, or supported by TradingView. "TradingView" and related marks belong to their owner and are used here only to identify the app this tweak targets.
- The repository contains original tweak source, a Settings pane definition, and a build script. It contains no TradingView code, binaries, artwork, or other assets.
- **Do not distribute** the original IPA, a modified IPA, extracted app files or assets, account credentials, signing certificates, or provisioning profiles. Not here, not in issues, not in forks. Keep `build/` and `dist/` out of version control.
- Use it only with a copy of the app you obtained yourself, on devices you own. Modifying the app may conflict with TradingView's terms or the App Store's. That assessment, and compliance with the law where you live, is yours to make.
- It does not unlock, emulate, or bypass paid features. Requests for that are out of scope.
- Provided as is, with no warranty. Before relying on a patched build, confirm that market data, alerts, and order flows behave correctly.

## Dependencies and licenses

| Component | Pinned commit | License | Role |
|---|---|---|---|
| [ElleKit](https://github.com/tealbathingsuit/ellekit) | `1017a0d09606ea49ba8bc4d6cccc530d372e640e` | BSD 3-Clause, © 2022 Évelyne Bélanger | Runtime hooking library. Built from source and bundled as `libellekit.dylib`. |
| [insert_dylib](https://github.com/tyilo/insert_dylib) | `3c2593b753eb7c7648abf398402b1c89c0dd5cff` | No license file upstream at this commit | Host-side build tool that adds the load command. Compiled locally, never bundled. |

- `build.sh` enforces both pins and checks out exactly those commits.
- ElleKit's license text lives at `vendor/ElleKit/LICENSE` after the first build. The build copies it into the app as `Frameworks/ElleKit-LICENSE.txt` so the notice travels with the binary.
- No license has been chosen yet for this project's own source. Until one is added, standard copyright applies.
