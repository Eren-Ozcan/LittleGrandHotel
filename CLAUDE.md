# LittleGrandHotel

## Vision (summary; full text in docs/VISION.md)
Pillars, in priority order: 1) Unhurried growth 2) Pride in your own hotel 3) Cute dollhouse charm 4) Small daily moments 5) Fair monetization
Never: ads/IAP on web; interstitials on app open/resume; landscape; manual save-transfer UI.
Read docs/VISION.md before designing a new feature or a pillar-related change.
Stop and ask the user when a task conflicts with a firm item or the Never list.
Never edit VISION.md without the user's approval; update this summary in the same step.

## Store / Marketing Assets

Pictures repo folder: `C:\Projects\pictures\LittleGrandHotel\`.

The store upload images that used to be tracked under `docs/store/`
(`feature_graphic_1024x500.png`, `icon_512.png`, `screenshot_1_overview.png`,
`screenshot_2_lobby.png` and their `.import` files) are now gitignored — the
README never rendered them, so they were pure store assets. They live in the
private `pictures` repo under `LittleGrandHotel/repo-docs-store/`. The markdown
and HTML under `docs/store/` (store listing, privacy policy, IAP notes) stays
tracked. Their old blobs are still in git history; that was not rewritten,
since screenshots are not secrets.

**One exception (agreed 2026-08-18): `docs/media/`.** The README needs a playable-looking
demo, and GitHub can only render files it can reach, so a small README set lives in the
repo: `demo.gif` plus a few 540x960 stills, a couple of MB in total. Everything else —
the 1080x1920 originals, `demo.mp4`, feature graphic, icon — stays out, under
`docs/store-assets-originals/` and the private repo. Regenerate the set with
`tests/showcase.tscn` (see README) rather than hand-recording new files.

## Ad placement policy

Ad triggers, cooldowns and consent flow follow the studio-wide rules in
`C:\Projects\kb\studio\ADS_POLICY.md`. Read it before adding or
moving any ad trigger — in particular, interstitials are never shown on app
open/resume (that scenario uses the App Open format), and the full-screen ad
cooldown must stay persisted, not session-only.

## Licensing

Proprietary repo (all-rights-reserved `LICENSE`, Yilk Games); never replace it or leave a
scaffold's LICENSE in the root. Third-party components are recorded in `THIRD-PARTY-NOTICES.md`: the Figtree and
Pixelify Sans fonts (SIL OFL, texts in `assets/fonts/`), the AdMob addon (MIT,
Poing Studios) and GodotGooglePlayBilling (MIT, Godot Engine contributors). Both
addons must keep their `LICENSE` file — the MIT licence requires the notice to
travel with the code. When adding a font, addon or asset pack: keep its licence
text next to it, then add a row to the notices file.

## Firebase app settings (kept out of git)

`android/build/res/values/firebase.xml` holds the Firebase Android app settings, including
the Android API key, for Firebase Analytics (`src/autoload/analytics.gd`). It is gitignored
because this repo is public. The copy lives in `C:\Projects\pictures\LittleGrandHotel\firebase\`;
copy it into place on a fresh clone. The key is restricted in Google Cloud to
`com.littlegrandhotel.app` and its signing SHA-1s. Never commit it; check
`git status` before committing after an export.
