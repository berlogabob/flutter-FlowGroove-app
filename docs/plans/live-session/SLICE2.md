# Live session, slice 2: setlist mode (draft)

Goal (jam organiser): the host runs a setlist and followers move with it, song by song. Guests join from the event link.

## What already exists
- The host's metronome steps a setlist through `loadSetlistQueue`, `currentSetlistIndex` and `nextSetlistSong()`.
- Slice 1 publishes one `LiveSong` snapshot and the transport anchor; followers derive their position.
- `getEventView` (callable) serves the public event page behind a share token.

## Design
1. **Session doc gains `setlist`**: `{title, items: [{title, artist}], index}`. The full `song` snapshot stays for the current item only, so the doc stays small and followers need no extra reads.
2. **Host publishes on song change.** `LiveHostController` already listens to `metronomeProvider`. When `activeSong.id` or `currentSetlistIndex` changes, it writes the new `song` and `setlist.index` and resets the transport (`playing:false`, `anchorBar:0`) in one `update()`. There are no per-beat writes, as in slice 1.
3. **Going live from a setlist.** Going live with a setlist loaded snapshots the setlist titles. Going live with one song keeps `setlist` null, which is the slice 1 behaviour.
4. **Follower UI.**
   - A "Song 3 of 8" header and a next-song line under the next section.
   - A song change shows the new title for 2 s, then the waiting state until the host plays.
5. **Event link.**
   - When an event has a live session, the event doc holds `liveSessionId`. It is written through a callable by the event owner or a band editor, never by a client `.set()`; see the memory note on authz data.
   - `getEventView` returns it, and the event page shows "Join live", which opens `/live?s=`.
   - Guests still need to sign in, per Q2 of slice 1.

## Tasks (small, one file each)
| ID | File | What |
|---|---|---|
| S01 | `lib/models/live_session.dart` | `LiveSetlist` with JSON, optional on `LiveSession` |
| S02 | `test/models/live_session_test.dart` | Round trip with and without a setlist |
| S03 | `lib/repositories/live_session_repository.dart` | `changeSong(song, index)`: one update that resets the transport |
| S04 | `lib/providers/live_session_providers.dart` | Host listens for song and index changes and calls S03 |
| S05 | `test/providers/live_host_controller_test.dart` | One write per song change, transport reset |
| S06 | `lib/screens/live/live_follow_screen.dart` | "Song n of m" and next-song line |
| S07 | `functions/src/events.js` | `setEventLive` callable; `getEventView` returns `liveSessionId` |
| S08 | `functions/test/events.test.js` | Owner/editor allowed, others denied, demo denied |
| S09 | event page (web) | "Join live" button when `liveSessionId` is present |
| D1–D2 | `design/figcraft/specs/live_follow_setlist*.json` | Follower header and next-song line (dark and light), **user approval gate** |

## Open questions (defaults in brackets)
- Q1: Should followers see the whole setlist or only the next song? [next only]
- Q2: When the host ends the session, does the event's `liveSessionId` clear itself? [yes, on End]
- Q3: Should the follower click keep running across a song change? [no; it stops and waits for play]
