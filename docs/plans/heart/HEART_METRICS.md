# FlowGroove HEART metrics: Goals, Signals, Metrics and the dashboard

Status: 2026-12-12. Builds on the HEART section of the July 2026 UX audit and items P2-1…P2-6 of the
August 2026 fix plan (both are in the git history under `UXUI_audit/`). Every signal below is tied to an event name that the app logs today
(`lib/services/analytics_events.dart`, `lib/services/analytics_service.dart`) or that GA4/Firebase logs on its own.

What HEART is for here: usability tests and the test bot find *specific* problems. HEART tells you, week by week,
whether the fixes moved real behaviour (task success, retention). Use both: test → fix → watch the HEART number.

## Ground rules for reading the data

- **Consent-gated.** Nothing is collected when "Share usage analytics" (Settings ▸ Privacy) is off. Numbers are
  "users who share analytics", not all users. `consent_changed{enabled:0}` counts opt-outs.
- **Flags are numbers.** GA4 accepts only text and numbers, so every yes/no parameter (`is_band`, `enabled`,
  `has_setlist`, `has_key`, `has_bpm`) arrives as `1`/`0`. Before 2026-12-12 these went out as booleans, which
  the plugin drops in debug builds; trust those parameters only from the build after that date.
- **No content, no credentials.** No song text, search query, invite code or band name in the HEART events.
  `band_id` (an opaque id) is the only band key; it is for BigQuery, not a GA4 custom dimension (too many values).
- **Automatic events** (no app code): `first_open`, `session_start`, `user_engagement` (with engagement time),
  `screen_view` (from the router observer, one per named route), `app_remove` (Android).

## H — Happiness

Goal: the app feels reliable enough that musicians recommend it to their bandmates.

| Signal | Event / source | Metric |
|---|---|---|
| Asks for help | `support_contacted{channel: telegram\|whatsapp}` | Support contacts per 100 weekly active users (lower is better once the beta settles) |
| Leaves analytics | `consent_changed{enabled:0}` | Opt-outs per week (a trust signal, and a check on how much data you are missing) |
| Store rating | Play Console ▸ Ratings | Average rating and count of new ratings per release |
| Stability | Firebase Crashlytics (sent by the app, `firebase_crashlytics`); Play Console ▸ Android vitals | User-perceived crash rate and ANR rate |

Not built on purpose: an in-app satisfaction (CSAT) prompt. The July audit deferred it until the P0 fixes shipped;
it is new UI and needs a design decision. When it is wanted, add one event `csat_answered{score}`.

## E — Engagement

Goal: FlowGroove is part of the practice and gig routine, not just a song list.

| Signal | Event | Metric |
|---|---|---|
| Uses a tool | `tool_opened{tool: metronome\|tuner\|practice\|recorder}` (once per visit) | Tool opens per weekly active user, split by `tool` |
| Practises | `practice_session{length_ms}` | Practice sessions per active user per week; median `length_ms` |
| Plays the drum groove | `drum_play_started` | Users per week |
| Performs | `setlist_performed{is_band, song_count}`, `concert_mode_started{has_setlist}`, `stage_mode_entered`, `performance_sheet_opened` | Users who perform per week (any of the four) |
| Library grows | `song_added`, `lab_entry_added{type}` | Songs added per active user per week |
| Prepares gigs | `gig_override_set{is_band, has_key, has_bpm}` | Setlist songs given their own key/BPM per week |
| Overall | `user_engagement` (automatic) | Engagement time per active user; DAU/WAU ratio |

## A — Adoption

Goal: a musician who hears about FlowGroove, or is invited, becomes an active band member.

| Signal | Event | Metric |
|---|---|---|
| New user | `first_open` (automatic), `signup` | New users per week |
| Invite loop | `invite_generated` → `invite_link_opened` → `band_joined{source: link\|code}` → `band_opened` | Invite funnel conversion, step by step |
| Joins by link vs code | `band_joined{source}` | Share of joins through a link (link joins are the smooth path) |
| Starts a band | `band_created` | New bands per week |
| Sees band content | `band_content_viewed{type}` | % of new band members who open a band song within 7 days |
| Activation | `song_added` or `band_joined` or `band_created` within 1 day of `first_open` | D1 activation rate |

## R — Retention

Goal: bands keep coordinating in FlowGroove; rehearsals and shared setlists are the hooks.

| Signal | Event | Metric |
|---|---|---|
| Comes back | `session_start`, `user_engagement` (automatic) | Week-1 and week-4 user retention (cohort by first-open week) |
| Schedules | `rehearsal_created{band_id}` → `availability_voted{answer, band_id}` → `rehearsal_confirmed{band_id}` → `rehearsal_calendar_export` | Rehearsal funnel; rehearsals created per band per month |
| Band acts together | `availability_voted{band_id}`, `setlist_saved{is_band, band_id}` (by distinct `user_pseudo_id`) | % of bands with 2+ members active in the same week (BigQuery) |
| Shared setlists | `setlist_saved{is_band:1, band_id}` | Band setlists saved by a second member (BigQuery) |

## T — Task success

Goal: core tasks finish quickly and without silent failure.

| Signal | Event | Metric |
|---|---|---|
| Search works | `song_search` (query started) → `search_song_open` | Search success rate = `search_song_open` ÷ `song_search` |
| Filters work | `filter_zero_results{filter_type: key\|bpm, value}` | Zero-result filters per week, by value (exposes key-matching bugs) |
| Gets lost | `back_used{source: ui\|system}`, `menu_opened{screen}` | Back presses per session; screens whose menu is opened most |
| Recovers from mistakes | `undo_shown{action}` → `undo_used{action}` | Undo rate per action (high rate = the action is easy to trigger by accident) |
| Rehearsal planning finishes | `rehearsal_created` → `rehearsal_confirmed` | % of proposals confirmed within 7 days |
| Exports work | `rehearsal_calendar_export`, `setlist_exported`, `pdf_exported`, `csv_exported` | Exports per week (watch for drops after releases) |

---

# Dashboard recipe

Three layers, because each tool can do only part of the job:

1. **GA4 setup** (once): key events, custom dimensions, data retention, BigQuery export. This is P2-5.
2. **GA4 Explorations**: funnels and retention cohorts (Looker Studio cannot draw these from the GA4 connector).
3. **Looker Studio "HEART weekly" report**: one page per letter, for the weekly check. Band-level numbers come from
   BigQuery, because `band_id` has too many values for a GA4 dimension.

## 1. GA4 console setup (P2-5)

All in analytics.google.com, the FlowGroove app property (the one the Firebase project reports to, not the
marketing site's web stream). Needs the owner's Google account.

1. **Data retention**: Admin ▸ Data collection and modification ▸ Data retention ▸ Event data retention =
   **14 months**. Default is 2 months, and Explorations can only look back that far. Not retroactive, so do it first.
2. **Custom dimensions** (Admin ▸ Data display ▸ Custom definitions ▸ Create custom dimension, scope *Event*).
   Name = parameter, so reports read the same as the code:
   `tool`, `source`, `answer`, `channel`, `action`, `screen`, `filter_type`, `type`, `is_band`, `enabled`,
   `has_setlist`. Do **not** register `band_id` or `value`.
   New dimensions only fill from the day they are created (no backfill).
3. **Custom metrics** (same page ▸ Custom metrics, scope *Event*): `length_ms` (unit: milliseconds),
   `song_count` (standard).
4. **Key events** (Admin ▸ Data display ▸ Events ▸ star / "Mark as key event"; an event shows up there after it has
   fired once): `band_joined`, `band_created`, `setlist_performed`, `rehearsal_confirmed`, `practice_session`.
   One per HEART goal that matters most; don't star everything.
5. **BigQuery export**: Firebase console ▸ Project settings ▸ Integrations ▸ BigQuery ▸ Link, tick Google Analytics,
   daily export. Free tier is enough at beta volume. In the BigQuery sandbox, tables expire after 60 days unless
   billing is enabled; enable billing (cost stays at zero at this size) or accept the 60-day window.
6. **Check**: on a phone with a debug build, run `adb shell setprop debug.firebase.analytics.app com.flowgroove.app`,
   open Admin ▸ DebugView, tap through search → open song, propose a rehearsal and vote,
   save a band setlist. Each event should show with its parameters, flags as `1`/`0`.

## 2. GA4 Explorations (Explore ▸ Blank)

Build these four once; they keep their settings.

**A. Invite funnel** (Funnel exploration, open funnel off, "Make open funnel" off):
steps `invite_generated` → `invite_link_opened` → `band_joined` → `band_opened`. Breakdown: `source` (link vs
code). Note: the first two steps happen on different people (inviter, invitee), so read the step counts, not the
per-user conversion, between step 1 and 2.

**B. Rehearsal funnel** (Funnel, closed): `rehearsal_created` → `availability_voted` → `rehearsal_confirmed` →
`rehearsal_calendar_export`. Same caveat: the creator and the voters are different people; this shows where
proposals stall.

**C. Search success** (Free form): rows = Event name, filter Event name exactly matches `song_search` or
`search_song_open`, columns = Week, values = Event count. Search success = open ÷ search.

**D. Retention** (Cohort exploration): inclusion = `first_open`, return = `user_engagement`, granularity weekly,
metric = Active users, breakdown by `Platform`. W1 and W4 are the HEART retention numbers.

## 3. Looker Studio "HEART weekly" report

lookerstudio.google.com ▸ Create ▸ Report ▸ add data ▸ Google Analytics ▸ the FlowGroove app property.
Date range control at the top: last 12 weeks, compared to the previous period. Theme: plain.

| Page | Charts (GA4 data source unless noted) |
|---|---|
| Overview | Scorecards: Active users (7 days), New users, Engagement time per user, Key events. Time series: weekly active users. |
| H | Scorecard + weekly bar: `support_contacted` per 100 active users (calculated field below). Table: `consent_changed` by `enabled`. Text box with the Play rating and crash rate copied in each week. |
| E | Weekly bars: Event count of `tool_opened` broken down by `tool`. Scorecard: `practice_session` per active user. Bar: performers (Active users with event `setlist_performed` / `concert_mode_started` / `stage_mode_entered`). |
| A | Table: event counts of the invite funnel steps by week. Pie: `band_joined` by `source`. Scorecard: `band_created`. |
| R | Table: rehearsal funnel counts by week. BigQuery tables: "bands active together" and "W1/W4 retention" (queries below). Link to Exploration D. |
| T | Scorecard: search success (calculated). Table: `filter_zero_results` by `filter_type`, `value`. Table: `undo_used` ÷ `undo_shown` by `action`. Bar: `back_used` per session by `source`. |

Calculated fields (Looker Studio ▸ Resource ▸ Manage added data sources ▸ Edit ▸ Add a field):

```
support_per_100_wau  = SUM(CASE WHEN Event name = "support_contacted" THEN Event count ELSE 0 END) / Active users * 100
search_success       = SUM(CASE WHEN Event name = "search_song_open" THEN Event count ELSE 0 END)
                       / SUM(CASE WHEN Event name = "song_search" THEN Event count ELSE 0 END)
undo_rate            = SUM(CASE WHEN Event name = "undo_used" THEN Event count ELSE 0 END)
                       / SUM(CASE WHEN Event name = "undo_shown" THEN Event count ELSE 0 END)
```

If a CASE field errors with "can't mix dimensions and metrics", make one filtered scorecard per event instead and
use Looker Studio's *Blend data* to divide them.

### BigQuery queries (add with Add data ▸ BigQuery ▸ Custom query)

Replace `PROJECT.analytics_XXXX` with the dataset the export creates.

Bands with 2+ members active in the same week:

```sql
WITH band_events AS (
  SELECT
    DATE_TRUNC(PARSE_DATE('%Y%m%d', event_date), WEEK(MONDAY)) AS week,
    (SELECT value.string_value FROM UNNEST(event_params) WHERE key = 'band_id') AS band_id,
    user_pseudo_id
  FROM `PROJECT.analytics_XXXX.events_*`
  WHERE event_name IN ('availability_voted', 'setlist_saved', 'rehearsal_created',
                       'rehearsal_confirmed', 'band_content_viewed', 'band_opened')
    AND _TABLE_SUFFIX >= FORMAT_DATE('%Y%m%d', DATE_SUB(CURRENT_DATE(), INTERVAL 12 WEEK))
)
SELECT week,
       COUNT(DISTINCT band_id) AS active_bands,
       COUNTIF(members >= 2) AS bands_active_together,
       SAFE_DIVIDE(COUNTIF(members >= 2), COUNT(DISTINCT band_id)) AS share_together
FROM (SELECT week, band_id, COUNT(DISTINCT user_pseudo_id) AS members
      FROM band_events WHERE band_id IS NOT NULL GROUP BY week, band_id)
GROUP BY week ORDER BY week;
```

W1 / W4 retention by first-open week:

```sql
WITH first AS (
  SELECT user_pseudo_id, MIN(PARSE_DATE('%Y%m%d', event_date)) AS d0
  FROM `PROJECT.analytics_XXXX.events_*` WHERE event_name = 'first_open' GROUP BY 1
), active AS (
  SELECT DISTINCT user_pseudo_id, PARSE_DATE('%Y%m%d', event_date) AS d
  FROM `PROJECT.analytics_XXXX.events_*` WHERE event_name = 'user_engagement'
)
SELECT DATE_TRUNC(d0, WEEK(MONDAY)) AS cohort_week,
       COUNT(DISTINCT f.user_pseudo_id) AS new_users,
       SAFE_DIVIDE(COUNT(DISTINCT IF(DATE_DIFF(d, d0, DAY) BETWEEN 7 AND 13, f.user_pseudo_id, NULL)),
                   COUNT(DISTINCT f.user_pseudo_id)) AS w1_retention,
       SAFE_DIVIDE(COUNT(DISTINCT IF(DATE_DIFF(d, d0, DAY) BETWEEN 28 AND 34, f.user_pseudo_id, NULL)),
                   COUNT(DISTINCT f.user_pseudo_id)) AS w4_retention
FROM first f LEFT JOIN active a USING (user_pseudo_id)
GROUP BY cohort_week ORDER BY cohort_week;
```

## Weekly ritual (10 minutes)

Monday: open the Looker report, write one line per letter in the release notes draft ("T: search success 61% → 68%
after the key-filter fix"). Look at one Exploration only if a number moved by more than ~20%. At beta volume,
week-to-week noise is large: judge trends over 3–4 weeks, not single weeks.
