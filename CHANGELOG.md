# Changelog

What changes in each version of Sero, newest first. A change that fixes or
adds something adds its line under **Unreleased**, so the next version's notes
write themselves.

## Unreleased

## 1.2.2 — 1 December 2026

Faster pages:

- Typing into a page no longer makes Sero's form helper lay the whole page out
  again on every key, Enter no longer searches the whole page, and pages with
  no password or secret field aren't watched for them. Pages that add items
  as you type (to-do lists, chats, editors) stay fast. Speedometer 3.1 on a
  MacBook Air M1: 27.1 → 36.9 (a plain WebKit window: 38.1). Details in
  PERFORMANCE.md.

## 1.2.1 — 30 November 2026

New:

- Session cookies come back after a relaunch: a sign-in a site keeps only
  until the browser closes is saved privately on this Mac (never backed up or
  synced) and set back before the first page loads. Sign out of everything
  and deleting a space or profile erase it.

Fixed:

- With the address bar across the top, the extensions' puzzle and the pinned
  extensions' buttons sit at its end. In the sidebar's foot a narrow column
  left pinned extensions no room, so Pin to Toolbar seemed to do nothing.

Security and crash fixes:

- Scripts driving Sero through `./bench` need a session token: copy it in
  Settings › About › Developer (Copy Token) and set `SERO_BENCH_TOKEN`. A new
  token is made each time the bench opens or Sero restarts. Test runs need
  none.
- An agent finding words on a page no longer matches what follows `?` or `#`
  in a link's address, so a token there can't be guessed a letter at a time;
  a closed section's hidden-word count no longer reads scripts or hidden text
  inside it.
- A script defining a property on localStorage (as some web clippers do) no
  longer crashes the page and reloads it in a loop.
- Deleting a profile no longer crashes Sero when no page has opened yet.
- A tab closed or put to sleep frees its page's memory even while something
  still holds on to its view.
- Closing the last window stops the sound its tabs were playing.
- The name and password boxes of a site's sign-in prompt are single-line.

## 1.2.0 — 29 November 2026

- Speed in the Marketing panel: Google PageSpeed Insights' performance score
  in the Speed ring (mobile or desktop), lab metrics (LCP, CLS, TBT, FCP,
  Speed Index), real visitors' Core Web Vitals (LCP, INP, CLS) and the top
  five opportunities with their savings. Asked only from the Check Speed
  button, as it sends the page's address to Google; local and private
  addresses are never sent. This Mac's own timings (load, first byte,
  transfer size, requests) show right away.
- An optional PageSpeed Insights API key in Settings › Browsing › Pages ›
  Marketing tools, kept in the keychain.
- New versions: at launch and once a day, one anonymous request to GitHub for
  Sero's latest release; a newer one shows "New version" with Download, which
  opens its release page. Settings › About › Check for new versions switches
  it off. Sero › Check for Updates… uses it too.

## 1.1.0 — 29 November 2026

- The Marketing panel, redesigned: the site and its SEO, GEO and page-speed
  rings on a soft aurora strip, pill tabs, cards with Good / Needs work /
  Problem chips, "Fix these first" with Copy report, and copy buttons for
  canonicals and tag ids. New GEO tab (AI search readiness: AI crawlers in
  robots.txt, llms.txt, text without JavaScript, schema, answer-ready content,
  author and dates) and UTM tab (campaign links from saved templates, a QR
  code, a link checker, and Copy Link with UTM… in a link's menu).

## 1.0.0 — 28 November 2026

The first version of Sero.

- Tabs down the side or across the top, pinned tabs that keep their place,
  spaces and profiles with their own sign-ins, and one field for addresses and
  searches.
- An address bar across the top, with the tabs down the side (Settings ›
  Appearance › Window).
- Marketing tools (Settings › Browsing › Pages): SEO checks for the page in
  front, the marketing tags on it and the hits they send, and Google's results
  as someone in a chosen city sees them, numbered and saved as CSV.
- Ads and trackers blocked before they load, off per site.
- Passwords in the macOS keychain, brought over from Chrome, Arc, Brave and
  others.
- Reading mode, floating video, Split View, a small window for links from
  other apps, and Chrome extensions on macOS 15.4 or later.
