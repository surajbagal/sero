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

### 2. The box-swap MutationObserver watched every page (fixed in source, NOT yet built or measured)
- **Where**: `Forms.swift`, the "show password" swap observer, `observe(document, {childList, subtree})`.
- **Root cause**: every insertion and removal on every page made WebKit create mutation records and wrappers in Sero's world. jQuery's TodoMVC re-renders the whole list on each action, so this is its remaining 124 ms against 82 ms with Forms off.
- **Fix**: `watchSwaps()` starts the observer at the first box kept secret, by Forms (`keepSecret`) or by PageHands (the shared set's `add` is wrapped). Pages with no password box have no observer. `codeBox()`, run on every focus, also asks `texty()` last now.
- **Expected**: most of the gap between 33.5 and 38.9 (the score with Sero-world scripts off). Still to measure.

### 3. Checked and found not to be bottlenecks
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

## Still to do (usage limit reached)
1. `./build.sh`, then rerun Speedometer ×3 with fix 2 (`python3 Tests/perf/run.py "https://browserbench.org/Speedometer3.1/?startAutomatically=true" @Tests/perf/speedometer.js --runs 3`), and update this table.
2. `swift test` (the new `FormRelayLayoutTests`, `FormFieldCorpusTests`, `ContactFillTests`, `AgentControlTests`).
3. Relaunch Sero.
