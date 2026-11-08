# Little Grand Hotel: Vision
Last updated: 2026-12-06 · Status: approved (2026-12-06)

## One sentence
A relaxing, cute idle hotel game where you decorate a cutaway dollhouse hotel, collect shift income and grow it into a starred chain. (store-listing.md:45, README.md:52; tone: user 2026-12-06)

## Pillars (priority order; the higher one wins a conflict)
1. **Unhurried, no-pressure growth.** The hotel earns while you are away and waiting never feels punished; coming back is always rewarding. `[flexible]` (inferred; "relaxing", store-listing.md:45; offline cap 48 h, TODO.md:17)
2. **Pride in a hotel that is yours.** Decorating a room visibly raises its Style Score and tier; the player sees the hotel become prettier and bigger. `[flexible]` (README.md:51; inferred)
3. **Cute, readable dollhouse charm.** Chibi cutaway look, warm and light, easy to read on a phone. `[flexible]` (README.md:52,78; inferred as a feeling)
4. **Small daily moments, no dead ends.** Quests, daily rewards, weekly themes and achievements always give a next small goal; prestige gives a long-term reason to continue. `[test]` (README.md:53,61; TODO.md:47-48; inferred)
5. **Fair to the player.** Ads and purchases never ambush or block play; paying is optional convenience. `[flexible]` (inferred; the locked ad-placement rule lives in Never, CLAUDE.md:27-28)

## The finished game (1.0)
- Five-floor hotel, room types unlocked by level (Restaurant Lv.24, Rooftop Garden Lv.28), prestige at Lv.20 with +20% income. `[flexible]` (TODO.md:40,47,1170)
- 20 quests, 13 achievements, 7 weekly themes, shifts of 1/4/8/24 h, EN + TR. `[flexible]` (README.md:53,61; TODO.md:10,48)
- Android release plus a web demo; portrait only. `[firm]` (TODO.md:1275)
- 1.0 is the 1.0.7 scope; later content ships as 1.x updates. `[firm]` (user 2026-12-06)

## Never
- No ads and no purchases on web. (README.md:13-14)
- Interstitials never on app open or resume; that slot uses the App Open format. `[firm]` (CLAUDE.md:27-28)
- Landscape orientation: portrait lock kept (decided 2026-08-18, TODO.md:1275).
- Manual save-transfer UI: dropped 2026-08-20 (TODO.md:1254).
- Web portal distribution and CI: none for now (decided 2026-12-05, TODO.md:1283,1286).
- Store/marketing assets in the public repo. (CLAUDE.md:5-21)

## Open questions
- Cloud save on the web demo: gate off behind a `demo` feature? (decided by: user; TODO.md:1205-1207)
- Weekly theme visual variation (TODO.md:1281-1282) (decided by: user)
- Ad triggers review after production (TODO.md:1108) (decided by: data)

## Change log
- 2026-12-06: first draft inferred from README, CLAUDE.md, TODO.md and store listing.
- 2026-12-06: approved by the user in one batch, with the recommended answers to the open questions.
