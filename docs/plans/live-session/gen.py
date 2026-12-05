#!/usr/bin/env python3
"""Generates tasks.json for the live-session plan. Edit here, rerun; ledger keeps passed tasks."""
import json
from pathlib import Path

PRE = ("Match surrounding style. Change only the allowed files. No new dependencies. "
       "Do not run git commands. Do not create helper, temp or check files. "
       "When the file is written, stop immediately and reply DONE: do not re-read or re-verify it. ")
TERRA = "gpt-6.1-terra"
DESIGN_GATE = "waiting for design approval (D6)"
SPEC = "design/figcraft/specs/"
def spec_verify(f): return f"python3 design/figcraft/build.py check {SPEC}{f} && python3 design/surfaces.py --check && python3 design/ratchet.py"

T = []
def task(id, title, files, prompt, verify, executor="codex", after=(), **kw):
    if any(f.startswith("lib/") for f in files):  # lib edits shift surfaces.py anchors: regenerate the derived file in verify
        files = files + ["design/surfaces.json"] * ("design/surfaces.json" not in files)
        verify = f"python3 design/surfaces.py >/dev/null && {verify}"
    T.append(dict(id=id, executor=executor, finding="LIVE", title=title, files=files, prompt=PRE + prompt,
                  verify=verify, after=list(after), status="pending", suite=False, **kw))

# --- Phase D: FigCraft specs (codex luna). Light twin = copy of the dark spec.
SPEC_RULES = ("Read design/figcraft/SPEC.md first and reuse node vocabulary from "
              "design/figcraft/specs/song_map_playing.json, concert_mode.json and metronome_launchpad.json. "
              "Use only tokens, icons and node types those files or SPEC.md already use. "
              "Every gap/pad/radius/size/font value must be on the scale in design/tokens/tokens.json (no off-scale numbers): "
              "python3 design/ratchet.py must still pass (it fails when k4, the off-scale count, grows). ")
frames = [
    ("D1", "live_follow", "Live follow", 14, "lib/screens/live/live_follow_screen.dart",
     "Follower screen while the host plays. top: appbar titled with the song title, subtitle 'Live · following <host>', "
     "a small LIVE badge. body: (1) a horizontal section strip, one letter-coded pill per section span "
     "(Intro, Verse 1, Chorus, Verse 2, Chorus, Outro), the current one (Chorus) lit in its section colour, the rest dim; "
     "(2) a row with the orange pulse dot (as in concert_mode.json), bar:beat '17:3' in a large mono style and '120 BPM'; "
     "(3) a card 'Chorus' with a 4-line chord chart (chords above lyric lines, as performance_sheet.json draws chord lines), large type; "
     "(4) a smaller dim card 'Next: Verse 2' with its first 2 chord lines. bottom: an action bar with a 'Click' toggle chip (off) and a 'Leave' button."),
    ("D2", "live_follow_waiting", "Live follow · Waiting", 16, "lib/screens/live/live_follow_screen.dart",
     "Same frame as live_follow but stopped: body shows the section strip all dim, a centered column with an hourglass-style icon, "
     "'Waiting for the host to start', the song title and '120 BPM · 4/4', then a dim card 'Session ended' variant hint "
     "is NOT needed - just the waiting state. bottom: 'Leave' button."),
    ("D3", "live_host_badge", "Launchpad · Live host", 18, "lib/widgets/practice/launchpad_view.dart",
     "Copy metronome_launchpad.json's layout and add, in the transport row, a LIVE badge (accent colour) with a follower "
     "count '3 following' and an 'End' text button; keep everything else as in metronome_launchpad.json."),
    ("D4", "live_share_sheet", "Live share sheet", 20, "lib/widgets/live/live_share_sheet.dart",
     "Bottom sheet over a dimmed launchpad: title 'Go live', text 'Anyone signed in with this link follows your song.', "
     "a QR node drawn exactly as band_invite.json draws its QR, the link 'app.flowgroove.app/#/live?s=Xk29…' in a mono style, "
     "buttons 'Copy link' (tonal) and 'Share' (primary), and a dim 'Stop session' text button."),
    ("D5", "live_follow_tablet", "Live follow · Tablet", 22, "lib/screens/live/live_follow_screen.dart",
     "Wide (tablet on a music stand) version of live_follow. If SPEC.md documents a frame width/height key, use 1024x768; "
     "otherwise keep the default frame and lay the body out as a row: left 60% the current section chord chart, "
     "right 40% the next section plus the pulse dot and bar:beat. Section strip on top, as in live_follow."),
]
APPROVED = "drafted by Claude (design/figcraft/.scratch/live), user approved 2026-12-05; committed with Design-Approved"
for id, key, name, slot, src, what in frames:
    task(id, f"spec {key}", [SPEC + key + ".json"],
         SPEC_RULES + f'Create {SPEC}{key}.json: name "{name}", page "Song Map", mode "dark", slot {slot}, '
         f'source "{src}". No route key. {what}', spec_verify(key + ".json"), timeout=540, skip=APPROVED)
    task(id + "L", f"spec {key}_light", [SPEC + key + "_light.json"],
         f'Create {SPEC}{key}_light.json as an exact copy of {SPEC}{key}.json except: name "{name} Light", '
         f'mode "light", slot {slot + 1}. Follow how song_map_playing_light.json mirrors song_map_playing.json.',
         spec_verify(key + "_light.json"), after=[id], timeout=300, skip=APPROVED)

# --- Pure Dart logic: local-model comparison (ornith vs flint, codex fallback)
cmp = dict(executor="pi", compare=True, timeout=540)
task("L01", "LiveTransport model", ["lib/models/live_transport.dart"],
     "Create lib/models/live_transport.dart: `class LiveTransport extends Equatable` (package:equatable) with const constructor "
     "and final fields: bool playing; double bpm; int beatsPerBar; int anchorBar; int anchorServerMs; String? playingId; "
     "String? queuedId; int? queuedAtBar. Add `factory LiveTransport.fromJson(Map<String, dynamic> json)` tolerant like "
     "lib/models/section_span.dart (num -> toInt()/toDouble(), defaults: playing false, bpm 120, beatsPerBar 4, anchorBar 0, "
     "anchorServerMs 0), `Map<String, dynamic> toJson()` with the same keys (omit null ids), and props. Doc comment: the "
     "host's bar grid; followers compute position from anchorBar at anchorServerMs.",
     "dart analyze lib/models/live_transport.dart", must_contain=["class LiveTransport", "factory LiveTransport.fromJson", "toJson"], **cmp)
task("L02", "LiveSession model", ["lib/models/live_session.dart"],
     "Create lib/models/live_session.dart. Import lib/models/live_transport.dart, section.dart, section_span.dart. "
     "`class LiveSong` (Equatable, const): String title; String artist; double bpm; int beatsPerBar; List<Section> sections; "
     "List<SectionSpan> spans; fromJson/toJson using Section.fromJson/toJson and SectionSpan.fromJson/toJson (missing lists -> const []). "
     "`class LiveSession` (Equatable, const): String id; String hostUid; String status; LiveSong song; LiveTransport transport; "
     "`bool get isLive => status == 'live';` `factory LiveSession.fromJson(String id, Map<String, dynamic> json)` "
     "(id is the doc id, not in json) and `toJson()` without id with keys hostUid, status, song, transport.",
     "dart analyze lib/models/live_session.dart", after=["L01"],
     must_contain=["class LiveSong", "class LiveSession", "bool get isLive"], **cmp)
task("L03", "LiveSession JSON test", ["test/models/live_session_test.dart"],
     "LiveSession has a required `id` field (constructor arg); Section has a NON-const constructor, so never put it in a const list. Create test/models/live_session_test.dart (package:flutter_test). Round-trip LiveSession.fromJson('s1', x.toJson()) == x "
     "for a session with 2 sections (use Section(...) with id/name as lib/models/section.dart requires), 2 SectionSpans and a transport "
     "with playingId 'a', queuedId 'b', queuedAtBar 8. Second test: LiveTransport.fromJson({}) gives bpm 120, beatsPerBar 4, playing false. "
     "Third: toJson of a transport with null ids has no 'playingId' key.",
     "flutter test test/models/live_session_test.dart", after=["L02"], **cmp)
task("L04", "live clock", ["lib/utils/live_clock.dart"],
     "Create lib/utils/live_clock.dart importing ../models/live_transport.dart. "
     "`({int bar, int beat, double phase}) livePosition(LiveTransport t, int nowServerMs)`: if !t.playing return "
     "(bar: t.anchorBar, beat: 0, phase: 0.0). beatMs = 60000 / t.bpm; beatsF = (nowServerMs - t.anchorServerMs) / beatMs; "
     "whole = beatsF.floor(); total = t.anchorBar * t.beatsPerBar + whole; bar = floor division of total by beatsPerBar "
     "(correct for negatives: use (total / t.beatsPerBar).floor()); beat = total - bar * t.beatsPerBar; phase = beatsF - whole. "
     "Also `String? liveSectionAt(LiveTransport t, int bar)`: returns t.queuedId when queuedId and queuedAtBar are non-null "
     "and bar >= queuedAtBar, else t.playingId. One-line doc comments.",
     "dart analyze lib/utils/live_clock.dart", after=["L01"], must_contain=["livePosition(", "liveSectionAt("], **cmp)
task("L05", "live clock test", ["test/utils/live_clock_test.dart"],
     "Create test/utils/live_clock_test.dart. Transport: playing true, bpm 120, beatsPerBar 4, anchorBar 2, anchorServerMs 10000, "
     "playingId 'a', queuedId 'b', queuedAtBar 3. Expect livePosition at: 10000 -> bar 2 beat 0 phase 0; 10500 -> bar 2 beat 1; "
     "10250 -> bar 2 beat 0 phase closeTo(0.5, 1e-9); 12000 -> bar 3 beat 0; 9500 -> bar 1 beat 3. Not playing at 99999 -> bar 2 beat 0. "
     "liveSectionAt: bar 2 -> 'a', bar 3 -> 'b', bar 9 -> 'b'; with queuedId null -> 'a'.",
     "flutter test test/utils/live_clock_test.dart", after=["L04"], **cmp)
task("L06", "clock offset", ["lib/utils/clock_offset.dart"],
     "Create lib/utils/clock_offset.dart: `class ClockSample { const ClockSample({required this.sentMs, required this.serverMs, "
     "required this.receivedMs}); final int sentMs, serverMs, receivedMs; int get rttMs => receivedMs - sentMs; }` and "
     "`int pickOffset(List<ClockSample> samples)`: throws ArgumentError when empty; takes the sample with the smallest rttMs and "
     "returns serverMs - (sentMs + receivedMs) ~/ 2. Doc comment: add the result to local wall-clock ms to get server ms.",
     "dart analyze lib/utils/clock_offset.dart", must_contain=["class ClockSample", "int pickOffset("], **cmp)
task("L07", "clock offset test", ["test/utils/clock_offset_test.dart"],
     "Create test/utils/clock_offset_test.dart: samples (sent 0, server 1000, received 100) and (sent 200, server 1300, received 220): "
     "pickOffset == 1090. Single sample (0,1000,100) -> 950. Empty list throwsArgumentError.",
     "flutter test test/utils/clock_offset_test.dart", after=["L06"], **cmp)
task("U01", "shared PulseDot", ["lib/widgets/pulse_dot.dart", "lib/screens/concert_mode_screen.dart"],
     "Move the private _PulseDot widget from lib/screens/concert_mode_screen.dart into a new public `PulseDot` in "
     "lib/widgets/pulse_dot.dart, unchanged in behaviour (same fields pulse/isPlaying, sizes, comments, imports it needs). "
     "In concert_mode_screen.dart delete the class, import ../widgets/pulse_dot.dart and use PulseDot(...) at the old call site.",
     "dart analyze lib/widgets/pulse_dot.dart lib/screens/concert_mode_screen.dart && flutter test test/screens/concert_mode_screen_test.dart",
     must_contain=["class PulseDot"], **cmp)

# --- Backend (codex)
task("F01", "serverTime callable", ["functions/src/time.js", "functions/index.js"],
     "Create functions/src/time.js in the style of functions/src/bands.js: export `serverTimeHandler = () => ({ ms: Date.now() })` "
     "and `serverTime = functions.https.onCall(() => serverTimeHandler())` (no auth requirement: it returns only the clock). "
     "Export serverTime from functions/index.js the way the other callables are exported.",
     "cd functions && node -e \"const t=require('./src/time'); if (typeof t.serverTimeHandler().ms !== 'number') process.exit(1)\"")
task("F02", "serverTime test", ["functions/test/callable-server-time.test.js"],
     "Create functions/test/callable-server-time.test.js in the style of callable-band-invite-info.test.js: serverTimeHandler() "
     "returns { ms } within 1000 ms of Date.now(), and the result has no other keys.",
     "cd functions && npx mocha test/callable-server-time.test.js", after=["F01"])
task("R01", "liveSessions rules", ["firestore.rules"],
     "Add to firestore.rules, next to the other top-level collections, a block for /liveSessions/{sessionId} using the existing "
     "helpers (isAuthenticated, isNotDemo(userId)): get if signed in; list never (the unguessable doc id is the capability); "
     "create if signed in, request.resource.data.hostUid == request.auth.uid and isNotDemo(request.auth.uid); update if signed in, "
     "resource.data.hostUid == request.auth.uid and hostUid unchanged; delete if signed in and resource.data.hostUid == request.auth.uid. "
     "One comment line explaining the capability-link model.", "grep -q 'liveSessions' firestore.rules", model=TERRA)
task("R02", "liveSessions rules test", ["functions/test/firestore-rules-live-sessions.test.js"],
     "Create functions/test/firestore-rules-live-sessions.test.js in the style of firestore-rules-event-guests.test.js. Cases: "
     "a signed-in stranger can get a session; list on liveSessions is denied; unauthenticated get is denied; host can create "
     "and update; a non-host update is denied; host cannot change hostUid; a demo user (users/{uid}.accessRole == 'demo') cannot create.",
     "cd functions && J=/Library/Java/JavaVirtualMachines/temurin-25.jdk/Contents/Home; JAVA_HOME=$J PATH=$J/bin:$PATH npm run test:rules", after=["R01"], model=TERRA, codex_timeout=1200)

# --- Client plumbing (codex)
task("L08", "live session repository", ["lib/repositories/live_session_repository.dart"],
     "Create lib/repositories/live_session_repository.dart in the style of lib/repositories/firestore_setlist_repository.dart. "
     "`class LiveSessionRepository { LiveSessionRepository(this._db); final FirebaseFirestore _db; }` with: "
     "`Future<String> create({required String hostUid, required LiveSong song, required LiveTransport transport})` "
     "(doc() auto-id; set hostUid, status 'live', song, transport, createdAt serverTimestamp, expiresAt = now + 12 h as Timestamp); "
     "`Future<void> updateTransport(String id, LiveTransport t)` using update({'transport': t.toJson()}) never set; "
     "`Future<void> end(String id)` update status 'ended'; `Stream<LiveSession?> watch(String id)` from snapshots(), null when missing.",
     "dart analyze lib/repositories/live_session_repository.dart", after=["L02"], must_contain=["class LiveSessionRepository"])
task("L09", "live session providers", ["lib/providers/data/data_providers.dart"],
     "In lib/providers/data/data_providers.dart add, following the existing repository-provider and StreamProvider.autoDispose.family "
     "patterns there: `liveSessionRepositoryProvider` (LiveSessionRepository(FirebaseFirestore.instance) or however the file obtains "
     "Firestore) and `liveSessionProvider = StreamProvider.autoDispose.family<LiveSession?, String>` watching repository.watch(id).",
     "dart analyze lib/providers/data/data_providers.dart", after=["L08"], must_contain=["liveSessionProvider"])
task("L10", "server clock service", ["lib/services/server_clock.dart"],
     "Create lib/services/server_clock.dart: `class ServerClock` taking a `Future<int> Function() fetchServerMs` (default: the "
     "'serverTime' callable via FirebaseFunctions.instance.httpsCallable('serverTime'), reading data['ms']) and "
     "`int Function() now` (default DateTime.now().millisecondsSinceEpoch). `Future<int> offsetMs()` takes 3 samples "
     "(ClockSample from lib/utils/clock_offset.dart), returns pickOffset, caches the Future so later calls reuse it. "
     "`int serverNow(int offset) => now() + offset`.", "dart analyze lib/services/server_clock.dart",
     after=["L06", "F01"], model=TERRA, must_contain=["class ServerClock", "offsetMs("])
task("L11", "live host controller", ["lib/providers/live_session_providers.dart"],
     "Create lib/providers/live_session_providers.dart with `LiveHostController` (Notifier<String?> = live session id or null) "
     "and its provider. Read lib/providers/data/backing_transport_provider.dart and metronome_provider.dart first. "
     "`Future<String> start(LiveSong song)`: create via liveSessionRepositoryProvider, then ref.listen backingTransportProvider and "
     "metronomeProvider. Remember the wall-clock ms whenever songBar changes (lastBarWallMs). Publish updateTransport ONLY when "
     "playing, bpm, beatsPerBar, playingId or queuedId changes (never per bar): anchorBar = current songBar, anchorServerMs = "
     "lastBarWallMs + server offset (ServerClock) - the metronome latency offset setting if the app exposes it; queuedAtBar = the "
     "queued launch bar if the transport state exposes it, else null. `Future<void> end()`: repository.end, cancel listeners, state null. "
     "Keep the repository and clock injectable via providers so a test can override them.",
     "dart analyze lib/providers/live_session_providers.dart", after=["L04", "L09", "L10"], model=TERRA,
     must_contain=["class LiveHostController"])
task("L12", "live host controller test", ["test/providers/live_host_controller_test.dart"],
     "Create test/providers/live_host_controller_test.dart with a fake LiveSessionRepository (records updateTransport calls) and a "
     "fixed ServerClock override. Start a session, then simulate: 4 songBar changes with nothing else -> 0 transport writes; "
     "a queuedId change -> exactly 1 write; a bpm change -> 1 more write. end() calls repository.end once.",
     "flutter test test/providers/live_host_controller_test.dart", after=["L11"], model=TERRA)

task("L13", "expose queued launch bar", ["lib/providers/data/backing_transport_provider.dart", "lib/providers/live_session_providers.dart"],
     "In BackingTransportState add `final int? queuedAtBar;` (constructor, copyWith, props if any) and set it wherever "
     "_launch queues a pad at its start bar (atBar); clear it when the queued pad starts or is cancelled. In "
     "lib/providers/live_session_providers.dart LiveHostController._transport() pass queuedAtBar: backing.queuedAtBar. "
     "No other behaviour change.",
     "dart analyze lib/providers && flutter test test/providers", after=["L11"], model=TERRA, codex_timeout=1200)

# --- UI (after the user approves the design PNGs)
gate = {}  # user 2026-12-05: no approval wait; design review is a QUESTIONS.md item
UI = ("Follow design/figcraft/SPEC.md 'Stable layout' (S1-S5): every state keeps the same size, padding and border width; "
      "reserve the widest border (3 px) in every state and make it transparent when off; no ternaries that change width/height/"
      "padding/border width; size proportional blocks with Expanded(flex: bars) not computed widths; tabular figures for "
      "changing numbers. Only lib/widgets components and MonoPulse tokens, no raw sizes or colours. "
      "`python3 scripts/check_stable_layout.py` must pass. Last step: run `python3 design/surfaces.py` (regenerates "
      "design/surfaces.json, required whenever a screen, sheet or route is added). ")
task("U02", "live section strip", ["lib/widgets/live/live_section_strip.dart"],
     UI + "Build LiveSectionStrip(spans, sections, currentSectionId) matching design/figcraft/specs/live_follow.json's section strip, "
     "using MonoPulse tokens and existing pad colours (see lib/widgets/practice/section_pad.dart).",
     "dart analyze lib/widgets/live/live_section_strip.dart", model=TERRA, **gate)
task("U03", "live follow screen", ["lib/screens/live/live_follow_screen.dart"],
     UI + "Build LiveFollowScreen(sessionId) matching live_follow.json, live_follow_waiting.json (design/figcraft/specs; light twins *_light.json). On widths >= 600 lay the current and next section side by side (60/40), as no tablet frame exists: watch "
     "liveSessionProvider, a Ticker computes livePosition with ServerClock offset, LiveSectionStrip, ChordChartView current + next "
     "section, PulseDot, bar:beat + BPM, waiting / ended states.", "dart analyze lib/screens/live/live_follow_screen.dart",
     after=["U01", "U02", "L04", "L09", "L10"], model=TERRA, **gate)
task("U04", "live route", ["lib/router/app_router.dart", "design/surfaces.json"], "Add /live?s=<id> route (query param, never extra) behind the signed-in "
     "redirect, with the same cold-start auth wait the /join link uses, building LiveFollowScreen(sessionId). "
     "Then run `python3 design/surfaces.py` to regenerate design/surfaces.json (the /live route maps to the Live follow frame by its source).", "dart analyze lib/router", after=["U03"], **gate)
task("U05", "live share sheet", ["lib/widgets/live/live_share_sheet.dart", "lib/utils/event_share_url.dart", "design/surfaces.json"],
     UI + "In lib/utils/event_share_url.dart add `String liveSessionUrl(String id) => '$eventShareOrigin/#/live?s=${Uri.encodeQueryComponent(id)}';` "
     "with a one-line doc comment. Create lib/widgets/live/live_share_sheet.dart: `Future<void> showLiveShareSheet(BuildContext context, "
     "{required String sessionId, required VoidCallback onStop})` opening a modal bottom sheet that matches "
     "design/figcraft/specs/live_share_sheet.json: title 'Go live', the body text, a QR of liveSessionUrl(sessionId) drawn with "
     "qr_flutter exactly as lib/screens/bands/band_invite_screen.dart draws its QR, the link text styled exactly `Theme.of(context).textTheme.bodySmall` (the spec's 'mono' has NO Dart equivalent: do not write MonoPulseTypography.mono or any fontFamily), 'Copy link' "
     "(Clipboard.setData + a snackbar, as band_invite_screen does) and 'Share' (share_plus, as band_invite_screen does) using "
     "CustomButton tonal/primary, and a text button 'Stop session' that pops and calls onStop. Run dart analyze on both files and fix every error.",
     "dart analyze lib/widgets/live lib/utils/event_share_url.dart", model=TERRA, codex_timeout=1200, **gate)
task("U05b", "go live in launchpad", ["lib/widgets/practice/launchpad_view.dart", "design/surfaces.json"],
     UI + "In LaunchpadView add the LIVE bar from design/figcraft/specs/live_host_badge.json above the pads. Host state: "
     "ref.watch(liveHostControllerProvider) (lib/providers/live_session_providers.dart) is the live session id or null. "
     "When null: a 'Go live' text button. On tap build LiveSong (lib/models/live_session.dart) from "
     "ref.read(metronomeProvider).activeSong (a Song: title, artist, sections) plus ref.read(backingTransportProvider).spans, "
     "bpm and beatsPerMeasure from metronomeProvider; await liveHostControllerProvider.notifier.start(song); then "
     "showLiveShareSheet(context, sessionId: id, onStop: notifier.end) from lib/widgets/live/live_share_sheet.dart. "
     "When non-null: an AppBadge 'LIVE', a qr_code IconButton that reopens the share sheet, and an 'End' text button "
     "calling notifier.end(). Show errors from start() in a SnackBar. Keep the bar the same height in both states (S1). "
     "Run dart analyze on the file and fix every error.",
     "dart analyze lib/widgets/practice/launchpad_view.dart && flutter test test/widgets", after=["U05", "L11"], model=TERRA,
     codex_timeout=1200, **gate)
task("U06", "follower click", ["lib/screens/live/live_follow_screen.dart"],
     UI + "LiveFollowScreen already has a _click flag that plays SystemSound.play(SystemSoundType.click) per beat: remove that "
     "SystemSound path and replace it with the app metronome as follows. When the Click chip is on and the transport is playing: set "
     "metronomeProvider.notifier.setBpm(transport.bpm.round()) and setTimeSignature to beatsPerBar/4, compute the server ms "
     "of the next bar boundary from livePosition (phase and beat) and start a Timer for (that - serverNow) ms that calls "
     "metronomeProvider.notifier.start(). Re-align (stop, then schedule again) when bpm, beatsPerBar, anchorBar or "
     "anchorServerMs change; stop the metronome when the chip is turned off, the host stops, the session ends or the "
     "screen is disposed. Add the comment `// shortcut: Timer start is accurate to ~1 frame, not sample-exact; add a "
     "scheduled start to the metronome engine if followers hear drift.` Do not change metronome_provider.dart.",
     "dart analyze lib/screens/live", after=["U03"], model=TERRA, codex_timeout=1200, **gate)
task("U07", "live follow widget test", ["test/screens/live_follow_screen_test.dart"],
     "Widget test for lib/screens/live/live_follow_screen.dart. Imports: package:material_ui/material_ui.dart (NOT package:flutter/material.dart: this repo wraps Material in material_ui, mixing both gives two ThemeData types), package:flutter_test/flutter_test.dart, package:flowgroove/theme/mono_pulse_theme.dart; wrap as test/screens/practice_regions/song_map/tempo_banner_test.dart does: ProviderScope(overrides) > MaterialApp(theme: MonoPulseTheme.theme, home: LiveFollowScreen(sessionId: ...)). Also override metronomeProvider only if the screen needs it to build. The waiting/ended overlay stays in the tree when hidden (Visibility with maintainState+maintainSize, design rule S4), so assert it with find.text(...).hitTestable(): findsOneWidget when shown, findsNothing when hidden; never plain find.text for that overlay. Override liveSessionProvider(id) with a StreamController "
     "stream and serverClockProvider with a fake ServerClock (offsetMs() returns 0, now() returns a fixed ms you control). "
     "Sessions need status 'live' (isLive) and a transport with playing false first: expect 'Waiting for the host to start'. "
     "Then add a session with playing true, bpm 120, beatsPerBar 4, anchorServerMs = your fixed now, playingId of a section "
     "whose chordChart is non-empty: pump(const Duration(milliseconds: 50)) (never pumpAndSettle: a ticker runs) and expect "
     "that section's name visible and no waiting text. Then status 'ended': expect 'Session ended'. Read the screen first "
     "for the exact texts and providers it uses.",
     "flutter test test/screens/live_follow_screen_test.dart", after=["U03"], model=TERRA, codex_timeout=1200, **gate)

task("U08", "resume /live after login", ["lib/providers/auth/auth_provider.dart", "lib/router/app_router.dart", "lib/screens/login_screen.dart"],
     "A signed-out user opening /live?s=<id> is sent to /login and the session id is lost. Copy the PendingEventTokenStore "
     "pattern in lib/providers/auth/auth_provider.dart: add PendingLiveSessionStore (secureStorage key 'pending_live_session', "
     "set/getAndClear) and pendingLiveSessionStoreProvider. In lib/router/app_router.dart, where a logged-out user is sent "
     "to '/login', stash state.uri.queryParameters['s'] when matchedLocation == '/live' (unawaited, like the join code). In "
     "lib/screens/login_screen.dart _afterLoginSuccess, after the pending event token and BEFORE the join code, read and "
     "clear the pending live session and, if present, context.go('/live?s=$id') and return. Run dart analyze on the three files.",
     "dart analyze lib/providers/auth/auth_provider.dart lib/router/app_router.dart lib/screens/login_screen.dart && flutter test test/router",
     after=["U04"], model=TERRA, codex_timeout=1200)

HAND = "written by Claude 2026-12-05 after codex did not converge (I24/I30/I31); commit 4024f2ae"
for t in T:
    if t["id"] in ("U05", "U05b", "U07"): t["skip"] = HAND

out = {"branch": "feat/live-session", "tasks": T}
Path(__file__).with_name("tasks.json").write_text(json.dumps(out, indent=1, ensure_ascii=False) + "\n")
print(len(T), "tasks")
