# Changelog

What changes in each version of Sero, newest first. A change that fixes or
adds something adds its line under **Unreleased**, so the next version's notes
write themselves.

## Unreleased

## 1.5.0 — 22 December 2026

The Keyword tab: type a keyword on any page and see how well that page is
optimised for it, and, when you ask, how it stands against what Google ranks
for it from the city you pick.

New:

- Marketing › Keyword, between GEO and Speed: a primary keyword and up to
  three more as chips. Where it appears: title (and whether near the start),
  meta description, H1 (Partly, naming the missing word), H2/H3, the first
  100 words (with the word it first appears at), the URL slug, image alt
  text (n of m), internal link text and structured data (LocalBusiness,
  Organization or Service, and the area it serves). Good, Partly, Missing.
- Smart matching with Apple's NaturalLanguage framework: lemmas, case and
  accents folded, little words such as "in" and "for" ignored, so word forms,
  reordered words and close variants count, and the variants found are
  listed.
- How it's used: times per 1,000 words, spread through the page in thirds,
  and a stuffing warning. No "keyword density %" target.
- Show on page: the keyword violet, its variants blue, and dashed "should
  appear here" marks on the H1 and first paragraph, in Sero's own script
  world; cleared when the tab closes or the page changes.
- Compare with Google, only when pressed: the SERP tab's search for the
  keyword from the chosen city (gl, hl, uule and its coordinates), then each
  of the top 10 loaded once in a hidden page with a throwaway cookie jar,
  three at a time, images and fonts not fetched, no history, about 20
  seconds in all. The top 10 with this page marked if it ranks, length bars
  against the median, the topics most of them cover (missing in red, covered
  in green), the sections they have and this page lacks (grouped by meaning
  with NaturalLanguage's sentence vectors), and the kind of page Google shows
  (local, directory, service, article, product, category) against this one.
- No Apple Intelligence: every line is Sero's own rules, the same on every
  Mac. The weakest paragraph for the keyword, with Show.
- One Checklist that shows only what needs work (Show all for the rest),
  and Compare with Google in one card, a line per finding.
- The Keyword score, 0–100: 40% placement, 40% content depth (after Compare;
  before, from placement and usage, and it says so), 20% intent and
  relevance. Fix these first, Copy report, and the keywords and last score
  remembered per client space and page.
- ./bench keyword drives the tab for scripts.

Better:

- Keyword › 📍 Search from: pick the city Google is searched from, or type
  a place as Google names it, right above Compare with Google. The SERP
  tab shares it, and it is remembered.
- The Marketing panel's tabs are a segmented control: equal widths, the
  chosen one a white raised segment, no shrinking labels.

## 1.4.0 — 13 December 2026

The Creative Checker: check an ad before you spend money on it. Everything
runs on this Mac with Apple's own frameworks (Vision, AVFoundation, Speech,
Core Image and, where it is on, Apple Intelligence): no uploads, no network
calls, no new dependencies, and no script of the checker's in any page.

New:

- Window › Creative Checker… (⌥⇧⌘A): drop, paste (⌘V) or open an image or a
  video. Right-click a picture or a video on any page › ✦ Check as Ad
  Creative fetches it through that tab's own data store, signed in as the tab
  is. The item finds the video under the click itself, even under a page's
  own layer. A video that streams in pieces (YouTube, Instagram, Facebook,
  LinkedIn) has no file to fetch: its frames are read from the page at the
  checker's times, with the page's own buttons over it set aside, into a clip
  that is checked like a file; its sound isn't, and the report says so. The
  page is put back as it was. The window shows the space it is checking in,
  and keeps a brand name per space.
- Placements, every rule in one file (CreativeSpecs.swift, with its sources):
  Meta Feed 1:1 and 4:5, Meta Stories, Meta Reels, YouTube Shorts, LinkedIn
  image and video, Google Display. Chips with a pass/fail dot, remembered.
  Fits this placement: size, aspect, file type and size, video length, and
  suggested crops centred on where attention is.
- Safe zones: Reels (14 % top, 35 % bottom, 6 % sides, the buttons column),
  Stories (14 % top and bottom) and Shorts (288/672 px top/bottom, 48/192 px
  sides) in red, with Sero's own neutral drawing of the app. Vision reads the
  text (Hindi where this macOS can), finds faces and a logo, and outlines
  what sits under the app.
- Attention: a heatmap from Apple's attention saliency and the share on the
  product, headline, price and logo, labelled a prediction, not eye-tracking.
  Feed: the ad between neutral posts in light and dark mode, flagging an edge
  that melts into the feed. Glance: a one-second flash at phone size, then
  which text was readable.
- Readable on a phone: text coverage, the smallest text in points at phone
  size, and text contrast (WCAG ratio).
- Rejection risk: personal attributes, guaranteed results, before/after,
  sensational health claims and offers without T&C, plus India packs (Drugs
  and Magic Remedies Act wording, RERA number, the market-risk disclaimer,
  T&C on offers); a category Sero suggests; headline and primary text
  lengths per placement; a Policy ring; safer wording by Apple Intelligence.
  "A risk warning, not a guarantee."
- Video: frames sampled densely through the first three seconds and by
  length after, scene changes, and a timeline of Voice (on-device speech),
  Text on screen and Hidden by the app's UI, with marks to jump to. ABCD
  cards: sound-off hook, first frame, first scene change; brand in the first
  5 s; captions for the speech, audio level and clipping; a call to action
  near the end; length per placement. Long videos show progress and can be
  cancelled.
- Ready, Attention and Policy rings; Fix these first (Apple Intelligence, or
  Sero's own top three); Copy report; Save preview PNG with the overlay; Jump
  to the first issue and Save frames for a video.
- Settings › Browsing › Pages › Check as Ad Creative shows or hides the
  right-click item. `./bench creative PATH` runs a file through the checker.

## 1.3.0 — 2 December 2026

Apple Intelligence, on this Mac. Everything it writes carries a ✦ badge and
is a suggestion: nothing is applied or sent by itself, nothing leaves the
Mac, and there is no account or key. It needs macOS 26 and Apple
Intelligence turned on; anywhere else none of it shows and Sero works as
before. Settings › Browsing › Apple Intelligence has a switch for each.

New:

- Marketing › SEO: Better titles and Better descriptions, three at a time
  (Write 3 more), each with its length checked against Google's ranges
  (titles 30–60 characters, descriptions 120–158) and a Copy button.
- Marketing › GEO: How AI sees this page, a two-sentence summary and a
  suggested summary for the top of the page; and FAQ for this page, up to
  five questions answered only from the page's text (an answer with a
  number or words the page doesn't have is left out), with Copy questions
  and Copy FAQ schema, FAQPage JSON-LD built by Sero, never by the model.
- Marketing › Write, a new tab after UTM: Google Ads headlines (30
  characters) and descriptions (90), a LinkedIn post, an Instagram caption,
  or campaign names in lowercase-hyphen form with Use in UTM; Friendly,
  Professional or Bold; every line's length checked; Write again, Copy all.
- Summarise This Page and Ask This Page, in the site card and the View
  menu: three bullets and the read time; answers from the page, and Show on
  page scrolls to the sentence that says so and highlights it.
- View › Group My Tabs: named groups for the space's loose tabs, shown in a
  sheet to apply as tab groups or ignore.
- Tidy tab titles, from the original project: long page titles shortened to
  what the page is about. Off unless turned on.

The page goes to the model as a short digest (title, description, headings,
first paragraphs, address, hours and phone), read only when a ✦ button is
pressed: no page script runs on its own, so pages are as fast as in 1.2.2.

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
