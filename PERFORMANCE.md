# Sero performance audit (Speedometer 3.1, MacBook Air M1, macOS 27.3)

## Method
- **Baseline**: `WebBaseline` target (`Sources/WebBaseline/main.swift`): one window, a default `WKWebViewConfiguration`, nothing of Sero's. `swift run -c release WebBaseline URL [JS]`.
- **Sero**: `Tests/perf/run.py` launches `build/Sero.app` as a `SERO_PROBE=perf` test world, on screen (`SERO_PERF_SHOWN=1`, test runs only), with the tab in front, and reads the result over `./bench`.
- **Isolation**: `SERO_PERF_OFF=all|page|sero|L<line>` (`Sources/Sero/PerfSwitches.swift`, test runs only) leaves scripts out of `Tab.arm`. Shield was toggled with the world's `shield` pref.
- **Micro benchmark**: `Tests/perf/index.html` runs TodoMVC-shaped steps in a same-origin frame.
- Raw results are in `Tests/perf/results/`. `python3 Tests/perf/summarize.py` tabulates them. Times are suite means in ms.

## Results
| Setup | Runs | Score | ES5 | ES6 Webpack | React | jQuery |
|---|---|---|---|---|---|---|
| Baseline (plain WKWebView) | 2 | **38.1** ±1.1 | 28.8 | 25.6 | 27.9 | 75.6 |
| Sero 1.2.1 as shipped | 3 | **27.1** | 105.2 | 116.2 | 55.9 | 137.0 |
| … page-world scripts off | 1 | 27.5 | 104.7 | 116.5 | 54.1 | 133.1 |
| … Forms script off | 1 | 35.1 | 27.9 | 27.3 | 31.7 | 82.1 |
| … every injected script off | 1 | 39.3 | 26.7 | 25.4 | 27.2 | 73.6 |
| **Sero with fix 1** | 3 | **33.5** ±0.2 | 34.0 | 36.3 | 40.5 | 124.5 |
| … with fix 1, Shield off | 1 | 33.6 | 33.2 | 35.9 | 40.5 | 130.1 |
| … with fix 1, Sero-world scripts off | 1 | 38.9 | 26.5 | 25.2 | 27.5 | 76.0 |
| **Sero with fixes 1–2** | 3 | **35.7** ±0.1 | 28.0 | 26.5 | 38.8 | 76.4 |
| … with fixes 1–2, Forms off | 1 | 38.6 | 27.4 | 25.5 | 27.5 | 76.2 |
| … with fixes 1–2, Sero-world scripts off | 1 | 39.3 | 27.1 | 25.0 | 27.0 | 75.2 |
| **Sero with fixes 1–3 (this commit)** | 3 | **36.9** ±0.4 | 29.0 | 26.9 | 33.9 | 77.3 |

Micro benchmark (`Tests/perf/index.html`, total ms per round, median): baseline 117–120; fix 1 125; fixes 1–2 124; fixes 1–3 120.

Runs where another app covered Sero's window (the page then gets no animation frames) are marked `covered` in the raw files and left out (`Tests/perf/run.py` checks the window through `bench probe`).

The gap is all in the TodoMVC suites, and all in scripts Sero injects into its own content world. Lit and WebComponents keep their input box in a shadow root, which the Forms script never sees, and they match the baseline. The page-world scripts, Shield, the WebView configuration and the release build cost nothing measurable.

## Bottlenecks

### 1. Forms script forced a synchronous layout on every key (fixed, measured)
- **Where**: `Sources/Sero/Forms.swift`, inside `FormRelay.script` (in every same-origin frame, Sero's world):
  - `texty()` calls `getBoundingClientRect()`.
  - `cells()` asked `texty()` first, on every `input` event.
  - `firstStep()` asked `texty()` first, from the capture-phase `keydown` Enter handler and from `focusin` → `caret`.
  - `named()` did the same.
- **Root cause**: the capture listener runs before the page's own handler. A page that types into a box and then adds a node (each TodoMVC item) was laid out again, the whole growing list, once or twice per item. That turned 100 insertions into roughly quadratic work inside the sync step.
- **Fix**: a new `textKind()` covers the kind and disabled checks without layout. `texty()`, the size check, now runs last, after every cheap test, and only for a box that could still qualify. `cells()` checks `maxLength === 1` first.
- **Also**: the `click` handler queued one `offer()` page scan per button click (100 Delete presses meant 100 scans). Clicks are now coalesced into one scan. The box-swap MutationObserver now walks removed nodes first, and walks added nodes only when a secret box was removed. What the script decides is unchanged.
- **Impact**: score 27.1 → **33.5**; ES5 105 → 34 ms; ES6 116 → 36 ms; React 56 → 41 ms.
- **Tests**: `Tests/SeroTests/FormRelayLayoutTests.swift` checks that typing 100 items makes zero `getBoundingClientRect` calls from Sero's world, that 100 Deletes cause at most 4 `querySelectorAll` calls, and that sign-in offers on Enter and on a button outside the form still work.

### 2. The box-swap MutationObserver watched every page (fixed, measured)
- **Where**: `Forms.swift`, the "show password" swap observer, `observe(document, {childList, subtree})`.
- **Root cause**: every insertion and removal on every page made WebKit create mutation records and wrappers in Sero's world. jQuery's TodoMVC re-renders the whole list on each action.
- **Fix**: `watchSwaps()` starts the observer at the first box kept secret, whether by Forms (`keepSecret`) or by PageHands (the shared set's `add` is wrapped; if the set already existed, it starts at once). A page with no secret box has no observer; until a secret box exists, the observer would have changed nothing anyway. `codeBox()`, run on every focus, also asks `texty()` last now.
- **Impact**: score 33.5 → **35.7**; jQuery 124.5 → 76.4 ms (baseline 75.6); ES5 34 → 28; ES6 36 → 26.5.

### 3. Every Enter looked through the whole page for password boxes (fixed, measured)
- **Where**: `Forms.swift`, the capture-phase `keydown` Enter handler, which called `pair()` and so `document.querySelectorAll(passwordBoxes)`.
- **Root cause**: React's complex-DOM TodoMVC has 6,631 elements, and the Enter for each of its 100 items paid 9 ms in total for that search. This was timed from Sero's world on the real page; the `labels` lookups cost 0.06 ms.
- **Fix**: `mayOffer(el)` answers first whether Enter in this box could send a sign-in, using the same tests `pair()` and `nameBox()` apply first:
  - a password box can;
  - any box inside a form can;
  - outside a form, a box can only be a sign-in's name box when it says so (`vouched`, `claimsName`) or is marked new-password (`sayNothing`).
  
  A form's own box is still judged in full.
- **Impact**: score 35.7 → **36.9**; React 38.8 → 33.9 ms.
- **Tests**: `FormRelayLayoutTests` checks that typing 100 items causes at most one whole-page search (the one on focus) and that Enter in a sign-in still sends it. `FormFieldCorpusTests` and `ContactFillTests` pass.

### 4. Still open: React complex DOM, about 6 ms
With Forms off, React runs at 27.5 ms, the same as the baseline; with all three fixes it takes 33.9 ms. The rest is somewhere in the Forms script's other listeners on React's large page. The likeliest is `focusin` → `caret()` → `judge()`, which still calls `pair()` once per focus. It is about 1 point of score. Next step: time it with the same method, wrapping DOM calls in Sero's world on the React app's own page.

### 5. Checked and found not to be bottlenecks
- **Page-world scripts** (`LiveRate`, passkey patches, `ExtensionExternal`): no effect (27.5 against 27.1).
- **Shield**: 33.6 against 33.5. The cosmetic list is short.
- **Release build**: `-c release -Xswiftc -Osize`, arm64 only. Page JavaScript runs in WebKit's own processes anyway.
- **UI-process churn**:
  - Scroll reports are rAF-throttled and deduped to hundredths (`Tab.scrolled`).
  - KVO fires only on real changes.
  - `SessionCookies` reads one store every 5 s for a minute after activity.
  - The Marketing panel polls every 2 s, and only while it is open.
- **Other Sero-world listeners**:
  - `PopupGesture` and `PageDrafts` return at once for untrusted events.
  - `IconRelay` watches `<head>` only.
  - Dusk, Translate and PageFind observers run only while those features are on.

## Summary
Sero 1.2.1 as shipped: **27.1**. With fixes 1–3: **36.9 ±0.4**. A plain WKWebView on the same Mac: **38.1 ±1.1**, and you measured Safari at 37.44. All three fixes are in `FormRelay.script`; what it decides about sign-ins, codes and contact boxes is unchanged.

`swift test`: 1,537 tests, 22 skipped, 2 failures. Both failures are the known flaky tests (`NoWindowsTests.testWindowsPanelsAndPopoversAreTransparentOnScreen`, `ApplePasswordsRowTests.testOverAPipeAProgramKilledAtLaunchIsRefusedQuietly`).
