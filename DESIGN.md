# STADIUM — Design System: "Night Match"

Every UI change in this app MUST follow this file. If something here conflicts with existing code, this file wins.
Goal: a premium, sporty, calm interface (think Strava / Nike Run Club dark mode) — not a generic "AI-made" Material app.

---

## 1. Principles

1. **Floodlit pitch at night** — dark, quiet surfaces; one bright lime accent used sparingly for what matters (free slots, primary action, "you").
2. **Numbers are heroes** — times, prices, player counts and dates are large, bold, tabular. Labels are small and muted.
3. **Calm by default, loud on purpose** — at most ONE lime element that draws the eye per screen section.
4. **Consistency over decoration** — same spacing, radius, and component everywhere. No one-off styles.
5. **RTL-first** — Hebrew is the main language; every layout must look correct in RTL and LTR.

## 2. Hard rules (DON'T)

- ❌ No emojis anywhere in the UI (titles, buttons, empty states, snackbars).
- ❌ No gradients, except: the subtle lime glow behind the logo on splash/login, and the dark shades behind the text on the home hero video (section 8; dark in both themes).
- ❌ No drop shadows on cards. Use a 1px border + surface color instead.
- ❌ No hardcoded colors, font sizes, paddings or radii in widgets. Always use theme tokens. (One exception: third-party brand buttons, section 6.)
- ❌ No default Material purple/blue, no default `ElevatedButton` look, no `Card` with elevation.
- ❌ No more than 2 font weights in one component.
- ❌ No centered long text. Body text aligns to the start (right in Hebrew).

---

## 3. Colors

Implement as a `ThemeExtension<AppColors>` + a full `ColorScheme`, for both dark and light.

### Dark (default)
| Token | Hex | Use |
|---|---|---|
| `bg` | `#0E0F11` | Scaffold background |
| `surface` | `#17191D` | Cards, sheets, inputs |
| `surfaceRaised` | `#1F2227` | Pressed/selected surface, dialogs |
| `border` | `#262A30` | 1px card/input borders, dividers |
| `textPrimary` | `#F5F6F7` | Titles, numbers, main text |
| `textSecondary` | `#8B9098` | Labels, meta info |
| `textDisabled` | `#4A4F57` | Disabled text, booked slots |
| `accent` | `#C8F169` | Primary buttons, free slots, active tab, highlights |
| `onAccent` | `#0E0F11` | Text/icons on accent |
| `accentSoft` | `#C8F169` @ 12% | Selected chip bg, badge bg |
| `warning` | `#F5B841` | Pending, payment due |
| `danger` | `#FF5C5C` | Cancel, errors, no-show |
| `info` | `#6CB4FF` | Neutral info, links in body text |

### Light
| Token | Hex |
|---|---|
| `bg` | `#F5F6F3` |
| `surface` | `#FFFFFF` |
| `surfaceRaised` | `#EEF0EC` |
| `border` | `#E3E5E0` |
| `textPrimary` | `#0E0F11` |
| `textSecondary` | `#5F656D` |
| `textDisabled` | `#A9AEB4` |
| `accent` | `#C8F169` (fills only) |
| `accentText` | `#4D7C0F` (accent-colored text/icons on light bg) |
| `onAccent` | `#0E0F11` |
| `warning` | `#C98A0B` |
| `danger` | `#E03E3E` |
| `info` | `#2F7DD1` |

Team colors (same in both themes): **Team A** `#C8F169` (accent), **Team B** `#6CB4FF`, **Team C (bench)** `#B39DFF`. Text on team-colored circles is always `#0E0F11`.

Status semantics (same in both themes): **free = accent**, **mine = accent outline**, **booked = textDisabled**, **pending = warning**, **cancelled/error = danger**.

---

## 4. Typography

Font: **Rubik** via `google_fonts` (supports Hebrew + Latin). One family for the whole app.
Use `FontFeature.tabularFigures()` for every time, price, score and count.

| Token | Size / Line height | Weight | Use |
|---|---|---|---|
| `display` | 32 / 38 | 700 | Big numbers (time on booking, countdown) |
| `h1` | 24 / 30 | 700 | Screen titles |
| `h2` | 18 / 24 | 600 | Section titles, card titles |
| `body` | 15 / 22 | 400 | Main text |
| `bodyStrong` | 15 / 22 | 600 | Emphasized body, list titles |
| `label` | 13 / 18 | 500 | Meta info, chips, field labels |
| `caption` | 11 / 14 | 500 | Badges, tiny meta. English caption may be uppercase + letterSpacing 0.8; Hebrew never uses letterSpacing |
| `button` | 15 / 20 | 600 | Buttons |

---

## 5. Spacing, radius, borders

- **Spacing scale:** 4, 8, 12, 16, 20, 24, 32, 48. Nothing else.
- **Screen padding:** 20 horizontal. **Between sections:** 32. **Inside cards:** 16. **Between list items:** 12.
- **Radius:** `sm` 10 (chips, badges, slot pills), `md` 16 (cards, inputs, buttons), `lg` 24 (bottom sheets, dialogs), `full` (avatars, dots).
- **Borders:** 1px `border` on cards and inputs. Selected state = 1.5px `accent` border.
- **Elevation:** always 0. Depth comes from `surface` vs `bg` vs `surfaceRaised`.
- **Touch targets:** min 48×48.

---

## 6. Components

Build these once in `lib/widgets/design/` and use them everywhere.

- **`PrimaryButton`** — full width, height 52, radius md, `accent` fill, `onAccent` text (button style). Loading = small spinner in `onAccent`, same size. Disabled = `surfaceRaised` + `textDisabled`.
- **`SecondaryButton`** — height 52, transparent, 1px `border`, `textPrimary`.
- **`CompactButton`** — for actions inside a card: height 44, radius sm, 1px `border`, `label` text, optional icon; `danger: true` for the red one. Two or more sit in a `Wrap`; three equal ones in a row go without icons so the words fit in both languages.
- **`ButtonWidth`** — wraps a page's main button: full width on a phone, at most 440 on a wide screen (680 for two side by side), from the start edge.
- **`ButtonPair`** — two buttons side by side, equally wide, 12 apart, the main one at the start; one under the other (main on top) when a label wouldn't fit whole (narrow phone, large text). Inside `ButtonWidth` (680). It decides while laying out, so it also works in Home's equal-height rows, where a `LayoutBuilder` throws.
- **`GhostButton` / text link** — no border, `accent` (dark) / `accentText` (light).
- **`DangerButton`** — like Secondary but `danger` text and border. Never a red fill.
- **Third-party brand buttons** (`brand_button.dart`) — the one exception to "tokens only": a button that opens another company's app keeps that company's identity, the same in both themes.
  - Waze, Google Maps, WhatsApp, Google sign-in: `BrandButton` = `SecondaryButton` (neutral border and text) + the brand's own logo in its original colors, 22 px (`assets/brands/`). Never a grey or lime version of the logo.
  - Sign in with Apple (iPhone, Android and the website, right under Google): the same `BrandButton`, with Apple's logo in black on light and white on dark. Apple allows no other color.
  - PayBox pay button: `PayboxButton` = the size and radius of `PrimaryButton`, filled PayBox blue `#00A3E0` with white text. Only for the button that opens the payment.
- **`StadiumCard`** — `surface`, 1px `border`, radius md, padding 16, no shadow. Optional `onTap` with `surfaceRaised` pressed state.
- **`SlotPill`** (time slot) — height 44, radius sm, time in `bodyStrong` + tabular.
  - free: `surface` + 1px `border` (neutral, as in the reference) + small 6px dot in `accent` (dark) / `accentText` #4D7C0F (light — lime on white is invisible)
  - selected: `accent` fill + `onAccent` text and dot
  - booked: `bg` fill + 1px `border` + `textDisabled` text and dot, line-through not used
  - mine: 1.5px `accentText` border (= `accent` in dark) + "שלך / Yours" caption + the free dot
- **`AppChip` (filters, sport type)** — height 36, radius full, unselected `surface` + border; selected `accentSoft` bg + `accent` text. Chips sit in one row that wraps (`Wrap`), never one chip per line. `dense` (side padding 12) for a short row that shares its line with a title. Every label goes through `tr()` — no English in Hebrew mode.
- **`AppSegmented`** (RSVP, My bookings tabs) — height 52 track on `surface` + 1px `border`, radius md, equal parts; selected part = `accent` fill + `onAccent`, others `textSecondary`. Nothing selected is allowed (not answered yet).
- **`AppChoice`** — the same control for a short choice in a form (2–4 options, e.g. booking length).
- **`AppNotice`** — one short note inside the page: `surface` + 1px `border`, `warning` info icon, `label` text in `textPrimary`. For limits and things to know, not for errors.
- **`AppBottomBar`** — the sticky bar of an inner screen: `surface`, 1px top `border`, its content inside the centered column, above the safe area. A list's "add" button lives here — no floating buttons.
- **`StatusBadge`** — caption text, radius sm, padding 4×8, bg = status color @ 14%, text = status color.
- **`AppTextField`** — height 52, `surface`, 1px `border`, radius md, label above field (label style, `textSecondary`), focus = 1.5px `accent` border. Errors in `danger` label under the field.
- **`AppPasswordField`** — the same field with an eye button. **`AppDropdown`** — same height, border and label; options open on `surfaceRaised`. **`FieldLabel`** — the label over a group of choices. One label per field: never a label *and* the same words inside the field; an example goes in as a hint.
- **`AppStepper`** — number with round minus / plus at the ends, for small counts (players per booking).
- **`RowGroup`** — a `StadiumCard` of rows with 1px `border` dividers. **`AppRow`** (icon, title, `label` subtitle, chevron) opens something, **`InfoRow`** (icon, label, value at the end, optional copy) only shows, **`SwitchRow`** turns something on. Icons `textSecondary`; a row's color changes only for `danger` or `warning`.
- **`StatTile`** — one big number in `display` over a `label` of up to two lines. Neutral by default; only a number that needs action gets a status color.
- **`PlayerCard`** (`lib/home/player_card.dart`) — a `StadiumCard` without padding. Top: a 128 px drawn pitch with the 80 px avatar (photo or initial) in its center circle. Then the name in `h1`, one `label` line "city · sports" (most played first), a badge only when something is wrong (email not verified).
  - Three numbers in one row, `display` + `label`, thin 1px dividers between them: משחקים · MVP · הגעה. All `textPrimary`: they are facts, not grades.
  - Under a divider: מגרש מועדף, then up to three teammates (avatar, name, games together), then one `caption` line on what attendance means.
  - **Only real data, counted from finished bookings. No ratings, levels, stars or "form".** Games = in the game, didn't say no, not marked as a no-show. MVP = won the vote, once it closed. Attendance = came ÷ said "coming", no-shows included; "—" under 3 such games. Saying "no" in time costs nothing.
  - Profile shows the full card. Tapping a player in the match room shows the same numbers in the sheet, titled "משחקים ששיחקתם ביחד": only games you were both at, never their other games.
- **`AppFormDialog`** — title, fields, then ghost cancel + `PrimaryButton`. Errors show inside the dialog. Long forms scroll; the buttons stay.
- **`PageList`** — the body of every scrolling screen: centered column (720, or 1100 for admin and grids) with 20 px sides. **`PageColumn`** — the same column for what sits above a list (search, chips). **`AdaptiveGrid`** — cards in 1–3 columns by width (a card is at least 400 wide before the row splits), 12 px gaps in both directions; the grid owns the gaps, so cards have no outer margin.
- **`AppTopBar`** — `bg` background, no elevation, no divider, title `h2`. Icons `textSecondary` 22px.
  - Inner screens with a back button (Booking, Match room, …): title **centered**, round bordered back button at the start, optional round action at the end.
  - Main tab screens (Home, My games, Profile, …): logo/title at the **start**, no back button.
  - **Tablets (iPad), upright and sideways:** a page never runs from edge to edge. Its column is 86% of the window, between 720 and its max (`AppSize.columnFor`): 720 of 834, 881 of 1024, 1027 of 1194, 1100 from 1280 up. The top bar, the page and the bottom bar use the same column. Never write a page width by hand; use `PageList`, `PageColumn`, `AppTopBar` and `AppBottomBar` with the same `maxWidth`.
  - Wide screens: the back button, title and actions stay **inside the centered content column** (same max width and 20 px padding as the page below: 720 on inner screens, 1100 on Home, grids and admin), never at the window's edges. Forms that are narrower than 720 pass their own width to the bar (`maxWidth`), so the back button always lines up with the edge of the page. A main tab's title must show in full on every width, up to 2560.
- **Android system bar** (back / home / recents, and the gesture line; the Android app only) — follows the theme through `AppTheme.withNavBar`, set once in the app's `builder`: light buttons on dark, dark buttons on light, never Android's grey veil (contrast off). Android 15+ draws the page behind it; where Android paints the bar itself (Android 14 and older) it is `bg`, and `surface` under an `AppBottomBar` or the booking bar.
- **Bottom navigation** — `bg` with 1px top `border`; active icon + label `accent`, inactive `textSecondary`; no indicator pill. The bar is as wide as the window; on a tablet or a computer the tabs stay together in a centered 720.
- **`SectionHeader`** — `h2` title + optional ghost action at the end ("הכל / See all").
- **`EmptyState`** — 48px outline icon in `textSecondary`, `h2` title, `body` subtitle, optional PrimaryButton. No emojis, no illustrations with colors. The content is at most 440 px wide, also on a desktop.
- **Saved texts** (notifications): they stay in the language they were written in. Show them with `savedText()`, so Hebrew reads right on an English screen and "20:00 - 21:30" keeps its order.
- **Loading** (`Skeleton`, `SkeletonList`) — skeleton blocks in `surfaceRaised` with a slow shimmer, matching the final layout. No full-screen spinners except splash.
- **Bottom sheets / dialogs** — `surface`, radius lg on top corners, 4×36 grab handle in `border`. On a tablet or a computer: sheets at most 640, dialogs and snackbars at most 560, centered.
- **Avatars** — circle, initials in `bodyStrong` on `surfaceRaised` when there's no photo.

Icons: Material Symbols **Rounded**, outline style, 22px default, 1 consistent set. Directional icons (arrows, chevrons) must flip in RTL.

---

## 7. Motion

- Durations: 150ms (press, toggle), 250ms (page/sheet), easing `Curves.easeOutCubic`.
- Selecting a slot: quick scale 0.97 → 1 + color fade.
- No bouncing, no confetti, no looping animations except the home hero video (section 8) and the small ball passing between players on the match-room pitch.
- Respect reduced motion: when the OS asks for reduced motion, show the poster image instead of the video and stop the ball.

---

## 8. Screen guidance

- **Home (player):**
  - **Hero video (top band only):** `assets/videos/stadium-hero.mp4` (real night-kick footage, silent, ~5.7 s loop) behind the header + greeting only, `BoxFit.cover`. Show `assets/videos/stadium-hero-poster.jpg` until the video is ready and on reduced motion. Muted, looping, `playsInline` on web; pause when the hero scrolls out of view, the app is in the background or another tab covers Home.
    - **Height:** on an upright phone (window narrower than 600) **40% of the screen height, min 300, max 420** (338 on an iPhone 14). Tablets, desktop and phones on their side: 236, growing with the width, **capped at 260**. The next-game card still starts on the first screen on an iPhone 14/15 (its time and date above the bottom bar).
    - **Framed on the kick:** the crop is worked out for the band's shape so the ball and the kicking foot (about 55% across and 71% down the picture) stay in view. An upright phone shows the whole height, with the kick a little off the middle on the side away from the text (left in Hebrew, right in English). A wide band shows the whole width, with the ball in the middle up and down and wholly in view.
    - **Always dark, in both themes; the video itself stays clear.** The shades use the **dark** `bg` (#0E0F11), never the light one, and sit only behind text: a soft oval behind the greeting and its line (dark `bg`@60%, solid to 70% of its radius, reaching 56 px beyond the text across and 32 px up and down), a smaller one behind the logo + "STADIUM" (48 / 24 px), and, on devices with a status bar, a shade behind it (dark `bg`@80% → transparent, the bar's height + 40 px). No gradient over the whole band. Greeting, wordmark and header icons on the hero use the **dark palette** (`textPrimary` white; the greeting's line `textPrimary` at 80%, since the dark `textSecondary` is too dim on the clear video; round header buttons with a dark fill and `border`) in both themes. Checked on every moment of the loop: the greeting ≥ 7:1, its line ≥ 5.5:1, the name ≥ 5.7:1, the status bar ≥ 3.9:1.
    - **Dark mode:** the video fades into `bg` over the bottom 20% of the band, BEFORE the next-game card — the card and everything below sit on solid `bg`.
    - **Light mode:** the hero is a dark band with rounded bottom corners (radius `lg` 24) that ends above the first card (16 px gap) — no fade into the light background.
    - **Text:** the header, greeting and subtitle align with the centered content column (same max width and 20 px padding as the cards), also on wide screens. The subtitle is one short line (e.g. "מארגנים משחק עם החברים"), max ~55% of the column width so it never runs over the ball; it truncates rather than wraps.
  - Greeting `h1` + one muted line, then the **next-game card**: label "המשחק הבא · בעוד X ימים", big `display` time, date · venue, players count `12/14` + avatar stack + "חסרים עוד N". From 1024 wide, Home's cards sit two abreast, equally tall.
  - **RSVP on the card:** if the user hasn't answered → `warning` badge "ממתין לאישור שלך", the line "אתה מגיע למשחק?", and two buttons side by side: `PrimaryButton` "מגיע" + `SecondaryButton` "לא מגיע". After "מגיע" → accent badge with a check icon "אישרת הגעה" and buttons become `PrimaryButton` "לחדר המשחק" + `SecondaryButton` "שינוי". After "לא מגיע" → `danger` badge "לא מגיע" + the same two buttons. "אולי" (answered in the match room) → `warning` badge "ענית אולי" and the card keeps asking. Uses the same attendance data as the match room.
  - **Organize a game** is what Home is for: the first card, `h2` "ארגן משחק", one muted line, and the page's lime `PrimaryButton` "ארגן משחק", for guests too (they're asked to sign in; "כניסה / הרשמה" on the guest card is a `SecondaryButton`). No card says "book a court" or "find a court": the courts are in the list lower down. Only a game coming up goes before it, since its RSVP is the lime button then; the organize card follows with a `SecondaryButton`.
  - **No game / not loaded:** with no game in the coming week there is no card for it, just the organize card and the line "מארגנים משחק עם החברים". If the lists didn't load → a `StadiumCard` "לא הצלחנו לטעון את המשחקים שלך" + `SecondaryButton` "נסה שוב".
  - **Open games:** with games looking for players in the chosen city, a card among the others: `h2` "3 משחקים מחפשים שחקנים בנצרת" ("משחק אחד מחפש…"; no city on "all cities"), one muted line, `SecondaryButton` "לרשימת המשחקים" at the bottom of the card (in line with the RSVP buttons beside it); the whole card opens the list on that city. With none, instead one small `RowGroup` row "משחקים שמחפשים שחקנים" + `label` "כרגע אין משחקים פתוחים ב<city>" (just the title until the list loaded), always there. It sits under the cards, the full width of the column, never in the two-column grid (it would leave an empty half beside it).
  - A venue that isn't connected keeps its tile: a neutral tag "לא מחובר" where the price would be, and the drawn pitch unless the photo is ours.
  - Sports `AppChip`s → "מגרשים קרובים" list of `StadiumCard`s.
- **Venue / booking:** venue photo (radius md, 16:9) → name `h1` + city `label` → date strip (7 days, selected = accent fill) → grid of `SlotPill`s (3 columns) → sticky bottom bar on `surface` with price (`display` small/`h1`) + PrimaryButton.
  - Inner screen: `AppTopBar` "הזמנת מגרש" centered, round back at the start, one round action at the end: the court's link. On phones it opens the system share sheet (share icon); on the website it copies the link (link icon). Content in one centered column (max 720).
  - Photo: swipeable court photos with page dots, else the drawn pitch; 16:9 but **at most 300 px high** on wide screens so the times stay in view.
  - Under the name: one `label` line "city · sport · up to 2 amenities" (max 2 lines), the address, Waze / Google Maps as two `BrandButton`s with their logos, the venue's courts as `AppChip`s.
  - Date strip: exactly 7 tiles across the column (weekday `caption` above the day number), the next 7 days scroll.
  - "שעות פנויות" `h2` + "משחק של N דק'" `label` at the end; pills show the start time; a legend (פנוי · תפוס · ההזמנה שלך) under the grid. 4 columns when the column is wider than ~520.
  - Players see free / taken only (why a time is taken is the admin's business). **Mine** = the player's own booking or joined game at that court and time. A taken time the player can wait for shows a small bell; tapping it opens the waitlist dialog.
  - Bottom bar: the button waits (disabled) and the line says "בחר שעה" until a time is picked; then the line shows the range "20:00–21:30".
- **Court that isn't connected** (`PlaceScreen`; its venue's owner hasn't agreed to take bookings in the app): players organize their own game there, on one screen that works like booking. Never a price, a booking, the store or the school.
  - `AppTopBar` "פרטי המגרש" with share, then `BookingLayout`: the drawn pitch at most 120 high (a photo only when the owner marked it "התמונה שלי", at its usual height); name `h1` + neutral `StatusBadge` "לא מחובר"; city · sport; address; the venue's courts; Waze / Google Maps `BrandButton`s; an info `AppNotice` "המגרש לא מחובר ל-STADIUM. את המגרש סוגרים מול המגרש עצמו.".
  - Date strip (14 days) → "באיזו שעה?" `h2` + "משחק של N דק'" → `SlotPill`s for every full hour, 06:00 to 23:00, whatever the court's own hours are; a game is two hours. The title never says "free" and there is no legend: the app doesn't know what is free there, and games never take a time from others. Only the player's own game is marked ("שלך"). Then "כמה שחקנים?" `h2` + `AppStepper`, starting at the court's usual number.
  - Sticky bar: `PrimaryButton` "ארגן משחק" and the picked time beside it (until then "בחר שעה"), no price. One tap creates the game and opens the match room, with the same notice under its header and a neutral badge "לא הוזמן מול המגרש". A game at the same hours already: a dialog says which.
  - Last, a `RowGroup` row "בעל המגרש? צרו קשר" with the email address under it: opens an email with the court's name in the subject. No mail app: the address is copied, and a snackbar says so.
  - **Hidden venue** (`SwitchRow` "מוסתר" on each venue in the owner's screen, `venues/{id}.active: false`): players don't see it anywhere, its direct link included. Nothing is deleted, and its admins keep their screen. Hiding asks first and says how many upcoming games and weekly slots are still there. Hidden venues stay at the end of the owner's list.
  - Bookings and fixed slots made before show a `warning` badge "לא הוזמן מול המגרש" and no price.
- **Organize a game** ("ארגן משחק" on Home): always at a court from the list. A sheet "איפה משחקים?" with a row per place (the public court first, then Home's city; a search field from 7 places on), and the picked one's page opens. With a single place, straight to its page.
  - **The public court** ("מגרש ציבורי", `venues.regionEn: "All cities"`): for any regular game. Shown first and in every city, with "כל הערים" for its city; it adds no city to the filters. No address, no map buttons and no "בעל המגרש?" row. Open games there show in every city.
- **Legal pages** (`web/terms.html`, `privacy.html`, `accessibility.html`): plain pages in one style. Linked from Login (`LegalLinks`), Profile (three rows of their own group) and Register ("ביצירת חשבון אתה מסכים לתנאי השימוש ולמדיניות הפרטיות", both parts underlined links in `accentText`, 48 high).
- **My games** ("המשחקים שלי"; the tab and the page): segmented control (Upcoming / Past), nearest game first → cards: date column at start (weekday, day number in `h1`, month in `caption`), court · time · price, `StatusBadge` at end (מארגן / שחקן / הסתיים) over the join code, the players bar, then one `SecondaryButton` "חדר המשחק", two compact actions and a red ghost "בטל הזמנה". A fixed weekly slot is its own card on top.
  - A game you wait for (its waiting list): a `warning` badge "בהמתנה, מקום 2" instead of the role, and a red ghost "לצאת מרשימת ההמתנה" instead of leaving. The players bar counts who holds a spot ("לא מגיע" doesn't).
- **Match room:**
  - **Just joined from a link:** a confirmation card on top, above the header: `surface`, radius md, 1.5px border in the tone's color, its icon (no emoji), the title in `bodyStrong`, one `label` line and a close button (×). Worked out from the booking as it is now, so it follows a change of answer ("לא מגיע" takes it away):
    - coming → accent, check icon: "נכנסת לרשימה · מקום 12 מתוך 15" (sign-up place of the game's limit) + "אישרת הגעה. אפשר לשנות את התשובה כאן בחדר.", or once drawn "אתה בקבוצה א׳" (ג׳ adds "· על הספסל").
    - coming past three full teams → `warning`, hourglass: "נכנסת לרשימה · בהמתנה, מקום 2" + "שלוש הקבוצות מלאות. מי שמוותר מפנה מקום לבא בתור."
    - maybe → `warning`, question icon: "סומנת כאולי" + "אתה ברשימה, אבל לא בקבוצות עד שתסמן מגיע."
  - **You:** wherever you appear, "אתה" replaces your name, in lime: on the pitch an accent name pill (`onAccent` text), on the bench and the waiting row an `accentSoft` tag in `accentText`, in a "מי מגיע?" row an `accentSoft` pill with your avatar.
  - Header card: big time, date · venue, `StatusBadge` "מאושר · בעוד X ימים", join code (tabular, letter-spaced) with copy.
  - RSVP segmented control: מגיע / אולי / לא מגיע (selected = accent fill). "אולי" is not coming yet: never on the pitch or the bench, never in the draw.
  - **Teams — usually 3 teams:** section title "קבוצות" + "N שחקנים · 3 קבוצות", and a team-size selector `AppChip`s: חמישיות (5) / שישיות (6) / שביעיות (7) on the same line. Only the booker picks; everyone else sees the size in play as one chip.
    - The draw uses only players who said they're coming. Two full teams play, the third is on the bench.
    - Fewer than two full teams: split evenly (8 in fives → 4 and 4), no bench.
    - More than three full teams: the extra players, in sign-up order, sit at the bottom of the bench card under a `warning` badge "בהמתנה".
    - Changing the size keeps everyone's team where it can: growing takes from the bench, shrinking sends the latest sign-ups to it.
    - Three teams above the game's player limit → `AppNotice` "המגרש מוגבל ל-N שחקנים — בקש מבעל המגרש להגדיל". Nobody is cut silently and the limit is never changed for the owner.
    - `SecondaryButton` "הגרל קבוצות" / "הגרלה מחדש" under the bench + ghost "בטל חלוקה". Booker only, until the game ends.
  - **Play with a friend** (on for every game unless the organizer turns it off):
    - A player who said מגיע, before the draw: under the RSVP, a `RowGroup` with one `AppRow`, group-add icon, "רוצה לשחק עם..." + `label` "בחר חבר מהמגיעים. רק אתה רואה את הבחירה.". With a pick, the friend's avatar (32) instead of the icon, "רוצה לשחק עם <name>" + "רק אתה רואה. אם גם הוא יבחר בך, תהיו באותה קבוצה.". Gone after the draw, for "אולי" / "לא מגיע", and when nobody else is coming.
    - The row opens a sheet titled "רוצה לשחק עם...": one `label` line on how it works, then everyone else coming in sign-up order (avatar, name, a check in `accentText` on the pick), and a centered ghost "בלי חבר" when there is a pick to clear.
    - Nobody sees anyone else's pick, not even the organizer. The organizer, before the draw, gets a `SwitchRow` above the draw button: "שחקנים יכולים לבחור חבר" with "N זוגות ביקשו לשחק יחד · ההגרלה תשאיר אותם יחד" ("זוג אחד ביקש…" for one), or how it works while there are none, or "ההגרלה אקראית לגמרי" when off. A count, never names.
    - The draw: pairs who picked each other play in the same team (as many as the teams hold), a one-sided pick when its team still has room, everyone else at random; sizes, the bench and the waiting list as always. With picking on it runs on the server: the button reads "מגרילים..." with a small spinner, and with no answer after 20 s a snackbar says "ההגרלה לא הושלמה, נסה שוב". With picking off, the phone draws as before.
  - **Pitch lineup:** a drawn pitch (`#15301F`, white lines at 22% opacity, faint vertical stripes), height ~280. Team A (accent) on the start half (right in Hebrew, left in English), Team B (blue) mirrored on the other. Each player = 34 px circle with initial + name label (11 px, on a dark 55% pill). Formations per half: 5 = GK, 2 DEF, 2 FWD; 6 = GK, 2 DEF, 1 MID, 2 FWD; 7 = GK, 3 DEF, 2 MID, 1 FWD. MVP = white 3 px ring + small accent tag "MVP · name" in the pitch corner. Legend above the pitch: Team A · "על המגרש" · Team B. The ball rests beside a player, never on a name. Tapping a player opens a sheet with their answer and the `PlayerCard` numbers for the games you played together; the booker can also move them, and into a full team it's a swap.
  - **Bench card:** `StadiumCard` "קבוצה ג׳ · על הספסל" with purple dot, caption "עולה נגד המנצחת" (until the game ends), and a row of purple player circles with their names.
  - **"מי מגיע?" card:** the players bar (12/14 · חסרים 2 · ₪ per player), then one small row each for אולי, עוד לא ענו and לא מגיעים; before the draw also מגיעים. `BrandButton` WhatsApp to ask the group.
    - The WhatsApp text (not UI, so the ⚽ in its first line stays): the game line, then a titled block each for מגיעים (N/limit, numbered), אולי, בהמתנה (numbered), עוד לא ענו (players in the game with no answer, in sign-up order) and לא מגיעים, then "להצטרפות ולאישור הגעה:" and the link. Empty blocks are left out. Names only: a phone number or email used as a name becomes "שחקן".
  - **After the game:** no RSVP and no footer; a room that is open when the game ends changes by itself (`GameClock`). The MVP vote (3 days, one vote each), then the result card; the result stays hidden until you voted.
  - Padel and tennis: two sides as rows of circles in one card. No pitch lineup, bench or team size.
  - Footer: `PrimaryButton` "הזמן חברים" in the `AppBottomBar`.
  - **Waiting list (a full game):** "לא מגיע" gives the spot away: the limit counts everyone else. A full game takes up to 5 more on a waiting list, in sign-up order; when a spot frees up the server moves the first one in (never past the limit), with no answer yet. One idea for players: "בהמתנה, מקום X", numbered in one line (past three teams first, then the waiting list). Waiting players are never in the draw.
    - **Waiting:** under the header a `StadiumCard`: hourglass in `warning`, `h2` "בהמתנה, מקום 2", one `label` line on how it works, ghost "לצאת מרשימת ההמתנה" (asks first). No RSVP and no footer: they're not in the game yet.
    - **Moved up, no answer yet:** an accent `AppNotice` with a celebration icon above the RSVP, "התפנה מקום ונכנסת למשחק! ענה "מגיע" כדי לשמור את המקום." (in place of the approved note).
    - **"לא מגיע" in a full game:** picking מגיע or אולי asks "המשחק מלא · להיכנס לרשימת ההמתנה?" (`PrimaryButton` "להיכנס לרשימת ההמתנה" + ghost "ביטול"), then a snackbar "נכנסת לרשימת ההמתנה · מקום 4". Waiting already: a snackbar with the place, no question. A spot freed up meanwhile: the answer is saved as usual.
    - **"מי מגיע?" card:** with anyone waiting, the players bar reads "15/18 שחקנים · 3 בהמתנה" (`warning`) instead of "חסרים N": every spot is held. A row "עלה מההמתנה · עוד לא ענה" for those who moved up and haven't answered (not in "עוד לא ענו"); their sheet's badge says the same in `warning`, and the organizer can take them out ("הוצא מהמשחק"), so the next one moves up. Then "בהמתנה · לפי סדר ההרשמה": numbered avatars and names in a wrap, continuing after any past three teams; the organizer taps a name to take it off (asks first).
    - **Requests:** a full open game leaves the open-games list but keeps its requests until it closes (2 hours before). "אשר" on a full game asks "המשחק מלא · להכניס את <name> לרשימת ההמתנה?", then a snackbar "<name> ברשימת ההמתנה, מקום 2".
- **Login / Register / Join by code:** one centered column, 440 wide on big screens; labels above fields, one `PrimaryButton`, Google and Apple as `BrandButton`s, guest as a `SecondaryButton`.
- **Invite (a join link, app and web):** no code field; the Join-by-code column (480).
  - `h1` "הוזמנת למשחק של <organizer>" (just "הוזמנת למשחק" without a name).
  - A `StadiumCard` like the next-game card: big time, day · date · court, players `N/limit` + "שחקנים". Under a divider: `label` "ברשימה", the avatar stack (4) + the first 6 names in `bodyStrong` ("יוסי, דני, רמי ועוד 3", at most 2 lines), then "חסרים עוד N". The public copy has no answers, so this is everyone on the list, the organizer first.
  - Then one clear question in `h2`, "להכניס אותך לרשימה?", and a `label` line "אפשר לשנות את התשובה אחר כך בחדר המשחק.". The answers are stacked, the main one first: `PrimaryButton` "כן, אני מגיע", `SecondaryButton` "אולי", centered ghost "לא הפעם".
  - Yes / maybe put them on the list and open the match room with the confirmation on top (Match room, below). "לא הפעם" joins nothing and goes Home.
  - Full (everyone holding a spot plus everyone waiting reach the limit): the question becomes `h2` "המשחק מלא · להיכנס לרשימת ההמתנה?" + one `label` line, `PrimaryButton` "היכנס לרשימת ההמתנה" and the ghost "לא הפעם"; the card adds "N בהמתנה". It opens the match room on the waiting card. Five waiting already: an `AppNotice` "המשחק מלא (18/18), וגם רשימת ההמתנה מלאה." + `SecondaryButton` "לדף הבית".
  - The players count is who holds a spot ("לא מגיע" doesn't). Cancelled or over: `EmptyState` with "לדף הבית". Already in the game or on its waiting list: straight to the match room, no confirmation.
- **Join by code, a full game:** under the game's card ("שחקנים: 18/18 · 2 בהמתנה") the same `h2` question, one `label` line and `PrimaryButton` "היכנס לרשימת ההמתנה"; then an `AppNotice` with an hourglass, "אתה בהמתנה, מקום 3…", and `PrimaryButton` "לחדר המשחק". Five waiting: an `AppNotice` instead.
- **Profile:** the player card (below), then `RowGroup`s: personal details, account. Log out and delete account come last, in `danger`.
- **Admin:** same components, denser: list rows height 56, tables use `label` text, stats cards show one big number (`display`) + caption.
  - Bottom navigation of five: Bookings, Schedule, Requests, Customers, More. The court's `AppChip`s stay on top of each tab.
  - Grid column of 1100; cards two abreast on a desktop and on a tablet from 1024 wide. Rare actions (change sport, remove a court) sit in a menu on the card, not as buttons.
  - Approve, reject and paid are outlined buttons — lime fill is only for the one main action of the screen.
  - Hours, sums and phone numbers are always left-to-right inside Hebrew text (wrap them in `\u2066…\u2069`).

---

## 9. Implementation notes (Flutter)

- `lib/theme/app_colors.dart` — `AppColors extends ThemeExtension<AppColors>` with dark + light instances.
- `lib/theme/app_text.dart` — text styles built on `GoogleFonts.rubik`.
- `lib/theme/app_dimens.dart` — `AppSpace`, `AppRadius` constants.
- `lib/theme/app_theme.dart` — `AppTheme.dark()` / `AppTheme.light()` returning full `ThemeData` (useMaterial3: true, scaffoldBackgroundColor, colorScheme, textTheme, inputDecorationTheme, filledButtonTheme, outlinedButtonTheme, chipTheme, bottomSheetTheme, dialogTheme, navigationBarTheme, dividerTheme, snackBarTheme). Components should look right even with plain Material widgets.
- Access tokens with `context.colors` / `context.text` extension getters. Helpers without a context use `uiText` and the older color names (`textSecondary`, `accentGreen`, …) in `lib/theme/colors.dart`: they are aliases of the same tokens.
- Replace existing tokens (`bgColor`, `textPrimary`, `textSecondary`, `kDarkPalettes`, ...) by mapping them to the new tokens first, then removing the old names.
- Use `EdgeInsetsDirectional`, `AlignmentDirectional`, `start/end` — never `left/right`.

---

## 10. Reference & assets

- Visual reference of Home, Booking and Match room: `design/night-match-reference.png`. Match it closely (layout, spacing, sizes, colors). Names, venues and numbers in it are sample data.
- Hero video: `assets/videos/stadium-hero.mp4` + `assets/videos/stadium-hero-poster.jpg` (stock footage from Mixkit; already compressed, no audio). Package: `video_player`.
