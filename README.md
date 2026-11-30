<h1 align="center">TradingViewPlus</h1>

<p align="center">
  <b>An unofficial iOS tweak for TradingView 2.144.1 (build 7), for jailed installs and rootless jailbreaks.</b><br>
  It removes the identified chart ad paths, seasonal and native promotions, and promoted search placements,
  and adds independent switches for the app's native analytics SDKs.
</p>

<p align="center">
  <a href="#verification"><img alt="Status: host-tested, not device-verified" src="https://img.shields.io/badge/status-host--tested%2C%20not%20device--verified-d97706?style=flat-square"></a>
  <a href="#requirements"><img alt="Target: TradingView 2.144.1 (7)" src="https://img.shields.io/badge/target-TradingView%202.144.1%20%287%29-1f2937?style=flat-square"></a>
  <a href="#requirements"><img alt="iOS 17.0+ on arm64" src="https://img.shields.io/badge/iOS-17.0%2B%20%C2%B7%20arm64-000000?style=flat-square&amp;logo=apple&amp;logoColor=white"></a>
  <a href="#installation"><img alt="Install: jailed or rootless" src="https://img.shields.io/badge/install-jailed%20%C2%B7%20rootless-2563eb?style=flat-square"></a>
  <a href="#dependencies-and-licenses"><img alt="Hooks: ElleKit pinned at 1017a0d" src="https://img.shields.io/badge/hooks-ElleKit%20%401017a0d-7c3aed?style=flat-square"></a>
  <a href="#how-it-works"><img alt="Language: Objective-C" src="https://img.shields.io/badge/language-Objective--C-438eff?style=flat-square"></a>
  <a href="#releases"><img alt="Release assets: jailed dylibs and a rootless deb" src="https://img.shields.io/badge/release-dylibs%20%2B%20.deb-2563eb?style=flat-square&amp;logo=githubactions&amp;logoColor=white"></a>
</p>

<p align="center">
  <a href="#what-it-covers">Coverage</a> ·
  <a href="#limitations">Limitations</a> ·
  <a href="#releases">Releases</a> ·
  <a href="#installation">Install</a> ·
  <a href="#build">Build</a> ·
  <a href="#settings">Settings</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#verification">Verification</a> ·
  <a href="#responsible-use-and-ip-notice">Responsible use</a>
</p>

> [!IMPORTANT]
> - **Unofficial.** Not affiliated with or endorsed by TradingView.
> - **One build only.** `build.sh` refuses anything except `com.tradingview.tradingviewapp` 2.144.1 (7). The release dylibs and the rootless package do not check the build, so matching it is on you.
> - **Host-tested.** A provisioned device was used for an early smoke test, but the current snapshot has not been device-verified, jailed or rootless.
> - **No app is distributed here, and nothing is unlocked.** Releases carry this project's tweak and ElleKit, never TradingView. You bring your own copy of the app. Paid features stay exactly as your account has them.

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

The Settings pane is added by `build.sh` only. The other [install routes](#what-each-route-includes) run the same gates, fixed at the defaults below.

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
- **Startup defaults.** `build.sh` also sets `FIREBASE_ANALYTICS_COLLECTION_ENABLED` and `firebase_performance_collection_enabled` to `NO` in `Info.plist`. The other install routes do not touch `Info.plist`.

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
- **No build check outside `build.sh`.** The release dylibs and the rootless package load into whatever TradingView build they meet. The per-hook checks described under [How it works](#how-it-works) are the only guard, and behaviour on any other build is unanalysed. On a jailbroken device, an App Store update is enough to get there.
- **App bundle changes come from `build.sh` only.** The Privacy pane, the two `Info.plist` startup defaults, and the display name are missing from release-dylib and rootless installs. There the four switches stay at their defaults and SDK startup relies on the runtime gates alone. How much the missing startup defaults matter is unverified.
- **Rootless package.** Never run on a jailbroken device. Installation, injection through the system ElleKit, and every hook in that environment are unconfirmed.
- **Chart cold start.** Until WebKit finishes compiling the rules, only the one observed ad loader URL is intercepted.
- **Hidden, not removed.** Watchlist and menu promotions are hidden and collapsed. The app may still count them as displayed.
- **Symbol search.** How the server responds to a request without `promo=true` is unverified.
- **Upgrade pill.** A feature snapshot cached before the override may keep the pill until it refreshes.
- **Modal backstop.** It triggers the app's teardown, but what the app's pending-flow queue does after a forced dismissal is unverified.
- **iPad and split layouts** were not analysed.

## Requirements

**Every route**

- TradingView **2.144.1 (7)**, bundle ID `com.tradingview.tradingviewapp`, that you obtained yourself.
- An arm64 device on iOS 17.0 or later.

**Jailed**

- A **decrypted** IPA of that build. `build.sh` rejects encrypted binaries and every other version.
- Your own Apple signing identity and provisioning profile.
- For the release dylibs: a signing tool that can place two dylibs in the app's `Frameworks/` directory. ElleKit ships with the release, so nothing else is needed.
- For `build.sh` instead: macOS with Xcode and the iOS SDK (last built with Xcode 26.5), with `git`, `python3`, `zip`, and `unzip` on the path, and network access for the first build, which fetches the two pinned dependencies.

**Rootless**

- A rootless jailbreak with ElleKit as its tweak injector (package `ellekit`).
- The app installed as usual. No IPA and no re-signing.

## Releases

Both variants, jailed and rootless, are published together as individual files on one [GitHub release](https://github.com/crowd/TradingViewPlus/releases), starting with the first release, `v1.0.0`. There is no zip to unpack.

| Asset | Variant | Contents |
|---|---|---|
| `TradingViewPlus.dylib` | Jailed | The tweak. arm64, unsigned. |
| `libellekit.dylib` | Jailed | ElleKit, built from the [pinned commit](#dependencies-and-licenses): the hooking runtime the tweak loads. arm64, unsigned. |
| `ElleKit-LICENSE.txt` | Jailed | ElleKit's license notice, published with its binary. |
| `TradingViewPlus-arm64.deb` | Rootless | The tweak as a package for rootless jailbreaks. It depends on the system `ellekit` package and does not bundle `libellekit.dylib`. |

- **ElleKit is the runtime, linked directly.** `TradingViewPlus.dylib` loads `@rpath/libellekit.dylib` and carries its own `@executable_path/Frameworks` run path, so the two dylibs only have to sit together in the app's `Frameworks/` directory. Beyond that placement the runtime needs nothing: no `CydiaSubstrate.framework`, no Substrate shim, and no special injection option in Feather or any other signer.
- **One rootless file.** The package is named exactly `TradingViewPlus-arm64.deb`, with no `rootless` in the name. It installs under `/var/jb` (Debian architecture `iphoneos-arm64`). There is no rootful package.
- **arm64 only.** The app's executable is arm64, so neither variant carries an arm64e slice.
- **Not an app download.** Every asset is a build of this repository's code and ElleKit only. None contains a TradingView binary, IPA, or asset.

## Installation

### Jailed

No jailbreak: the tweak goes into your own copy of the app, which you then re-sign and install. There are two ways to get it in.

**Release dylibs with your own signing tool**

1. Add `TradingViewPlus.dylib` and `libellekit.dylib` to your decrypted IPA of 2.144.1 (7). Both must end up in the app's `Frameworks/` directory.
2. Give the app executable a load command for `TradingViewPlus.dylib`, either `@rpath/TradingViewPlus.dylib` or `@executable_path/Frameworks/TradingViewPlus.dylib`. Signers that inject dylibs add it for you. `libellekit.dylib` needs none, because the tweak loads it.
3. Sign with your identity and profile, then install.

**`build.sh`**

Run the [local build](#build) and re-sign the IPA it writes. This is the only route that adds the Privacy pane and the `Info.plist` startup defaults.

**Signing notes**

- `build.sh` only ad-hoc signs (`codesign --sign -`), and the release dylibs are unsigned. A stock device will not install either as is.
- Re-sign every piece of nested code with your own identity and a matching profile, using the tool you prefer: `TradingViewPlus.dylib`, `libellekit.dylib`, the app's embedded frameworks, its three extensions (notification service, watchlist widget, widget intents), and the app itself.
- The app's entitlements include push notifications, Sign in with Apple, associated domains, app groups, and shared keychain groups. A different team usually cannot reproduce them, so features that depend on them may not work. This is unverified.
- iOS generally refuses to install a build from a different team over an existing install with the same bundle ID.
- No install path has been confirmed on a physical device yet. See [Verification](#verification).

### Rootless

A jailbroken device with its packages under `/var/jb`. The app stays as installed and is not re-signed.

1. Have ElleKit installed. The package depends on `ellekit` and does not bring its own copy.
2. Install `TradingViewPlus-arm64.deb` with your package manager, or as root with `dpkg -i TradingViewPlus-arm64.deb`.
3. Quit and reopen TradingView.

The package installs the tweak and a filter that limits it to `com.tradingview.tradingviewapp`. On a jailbreak use the `.deb`, not the raw dylibs: those are built for the app's `Frameworks/` directory. To undo it, remove the package.

### What each route includes

| | `build.sh` IPA | Release dylibs | Rootless package |
|---|:---:|:---:|:---:|
| Ad, promotion, and search hooks | Yes | Yes | Yes |
| Privacy gates | Yes | At defaults | At defaults |
| Settings → Privacy pane | Yes | No | No |
| `Info.plist` Firebase startup defaults | Yes | No | No |
| "TradingView+" display name | Yes | No | No |
| App build check | Enforced | None | None |
| ElleKit | In the IPA | `libellekit.dylib` asset | System `ellekit` package |
| Re-signing | Required | Required | Not needed |

"At defaults" means Firebase Analytics, Snowplow, and Firebase Performance off and Crashlytics uploads on, with no interface to change them. The tweak reads the app's own preferences, and only the pane writes them.

## Build

```bash
git clone https://github.com/crowd/TradingViewPlus.git
cd TradingViewPlus
./build.sh /path/to/your-decrypted-tradingview-2.144.1.ipa
```

`build.sh` writes a patched, ad-hoc signed IPA. An optional second argument sets the output path. The default is `dist/TradingViewPlus-2.144.1-adhoc.ipa`.

To build only the two release dylibs, with no IPA involved, run `./scripts/build-dylib.sh`. To produce `TradingViewPlus-arm64.deb` with Theos, run `./scripts/build-rootless.sh`. Outputs land under `dist/`.

<details>
<summary>What <code>build.sh</code> does</summary>

1. Fetches ElleKit and insert_dylib at their pinned commits and builds them: `libellekit.dylib` for iOS arm64, `insert_dylib` for the host.
2. Compiles `Sources/TradingViewPlus.m` into `TradingViewPlus.dylib` with `-Wall -Wextra -Werror`.
3. Unpacks your IPA and checks the bundle ID, version, and build number.
4. Sets the two Firebase startup defaults in `Info.plist`, adds the Privacy pane to `Settings.bundle` while keeping the original Licenses pane, and sets the display name to "TradingView+".
5. Confirms the executable is thin arm64, decrypted, and has room for one more load command, then adds `LC_LOAD_DYLIB @rpath/TradingViewPlus.dylib`.
6. Ad-hoc signs every dylib, framework, extension, and the app with their existing entitlements, validates the result with `dyld_info`, `otool`, and `codesign --verify --deep --strict`, and prints the SHA-256 of the output.

</details>

### CI and releases

The [Build & Release workflow](https://github.com/crowd/TradingViewPlus/actions/workflows/build.yml) builds both variants: the two jailed dylibs, compiled from this source and the pinned ElleKit and validated as Mach-O files, and the rootless package. Pushes to `main` and pull requests keep the outputs as workflow artifacts. A manual run with the `release` input also publishes the four [release assets](#releases). The local `build.sh` flow compiles the same sources rather than downloading them.

### Release versioning

Releases are created manually through the workflow's `release` input. The first release is **`v1.0.0`**. After that, the highest existing semantic-version tag is incremented using the selected bump:

| Bump | Meaning | Example |
|---|---|---|
| `patch` | Small fixes and maintenance: increment the last component | `1.2.1 → 1.2.2` |
| `minor` | Moderate updates: increment the middle component and reset patch to zero | `1.2.1 → 1.3.0` |
| `major` | Big updates: increment the first component and reset minor and patch to zero | `1.2.1 → 2.0.0` |

The workflow uses `scripts/next-version.py` for this calculation. If no releases exist, it starts at `1.0.0` regardless of the selected bump.

## Settings

The Privacy pane exists only in an IPA made by `build.sh`. With the release dylibs or the rootless package the app's settings are untouched, and the four switches stay at their [defaults](#privacy-switches).

After installing a `build.sh` IPA, open **Settings → TradingView+ → Privacy**. On iOS 18 and later, app settings sit under **Apps**.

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

The diagram shows the `build.sh` route. With the release dylibs, your signing tool does the injection step. With the rootless package, ElleKit's loader on the device loads the same code when the app starts.

- **Message hooks only.** Every hook goes through ElleKit's `MSHookMessageEx`, which swaps Objective-C method implementations at runtime. There are no inline function hooks and no patches to the app's code. The executable gains one load command and a new signature, nothing else, which is why the approach is expected to work without a jailbreak.
- **ElleKit, linked directly.** ElleKit is the only non-system library the tweak loads, as `@rpath/libellekit.dylib`, and `MSHookMessageEx` is the only symbol it takes from it. Nothing refers to `CydiaSubstrate.framework` or `libsubstrate.dylib`. Jailed, that path resolves to the copy beside the tweak in `Frameworks/`. On a rootless jailbreak it resolves to the system ElleKit.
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
Makefile, control, TradingViewPlus.plist  rootless Theos package, metadata, and main-app filter
scripts/build-dylib.sh                  build and validate the release dylibs
scripts/build-rootless.sh               build and validate the rootless arm64 package
scripts/next-version.py                 next release version from existing release tags
.github/workflows/build.yml             the Build & Release workflow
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
| Rootless package | Install and injection through the system ElleKit on a jailbroken device | **Open** |

> [!NOTE]
> The harnesses were disposable and are not part of this repository. Firebase behaviour was exercised against stand-ins modelled on the app binary, not against the real Firebase SDK.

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
| [ElleKit](https://github.com/tealbathingsuit/ellekit) | `1017a0d09606ea49ba8bc4d6cccc530d372e640e` | BSD 3-Clause, © 2022 Évelyne Bélanger | Hooking runtime, linked directly. Built from source at this commit for jailed installs and shipped as `libellekit.dylib`. The rootless package uses the device's `ellekit` package instead. |
| [Theos](https://github.com/theos/theos) | `8167f59de02fd32cf45b16bfcb1330dfa5c9974c` | See Theos and its subprojects | Builds the rootless package with `THEOS_PACKAGE_SCHEME=rootless` and `ARCHS=arm64`. Cloned recursively for that build only. |
| [insert_dylib](https://github.com/tyilo/insert_dylib) | `3c2593b753eb7c7648abf398402b1c89c0dd5cff` | No license file upstream at this commit | Host-side build tool that adds the load command. Compiled locally, never bundled. |

- `build.sh` enforces both pins and checks out exactly those commits.
- ElleKit's license text lives at `vendor/ElleKit/LICENSE` after the first build. The build copies it into the app as `Frameworks/ElleKit-LICENSE.txt` so the notice travels with the binary. Releases publish the same text as `ElleKit-LICENSE.txt` beside `libellekit.dylib`. The rootless package contains no ElleKit code.
- No license has been chosen yet for this project's own source. Until one is added, standard copyright applies.
