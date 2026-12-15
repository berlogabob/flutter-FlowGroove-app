# Solo female vocalist: seven test roles

The first focus group is singers who sing, often with no instrument. One role, the solo
female vocalist, walks through every part of the app in seven versions. She has the least
patience of any user for a tool that needs learning, so she is the hardest test of the
user flow, the UX/UI and the app's logic. If FlowGroove works for her, the other roles get
easier.

Names are roles, not people. Each role signs up as a new user on a fresh install (local
Firebase emulators only), so no seed data is needed. The clumsy-user bot plays them:
`scripts/clumsy_bot/roles.py`, roles `singer-*`.

## What every version shares

- Thinks in lyrics, key and feel, not bars and BPM.
- Key is the most important number: transposing to her range comes up for every cover.
- Phone first, often one hand, phone on a stand.
- Low patience for setup: the first song should be in within a minute.
- Often no instrument: needs a starting note or count-in, not a string tuner.
- Records herself a lot: audio notes matter more than the metronome.

## The versions

| Role | Who | Goal in the test | Areas it tests |
|---|---|---|---|
| `singer-cover` | Cover singer, paid gigs | Paste a numbered list into a gig setlist, set one song's key for this gig only, open it as on stage | Setlists, paste a list, per-gig key, Perform |
| `singer-own` | Sings her own songs, open mics | Add her song with lyrics, structure and key, put it in a setlist, find the lyric sheet export | Song form, structure editor, setlists, PDF export |
| `singer-student` | Sunday vocal lessons | Add the lesson song, record a take, write the teacher's homework, mark the chorus to practise | Recorder, audio notes, Practice, homework, regions |
| `singer-teacher` | Teaches one-to-one and a group | Create the group, get the invite, add a song in the group's key, schedule the weekly lesson | Bands, invites, rehearsals, key per song |
| `singer-instrument` | Sings with her own guitar | Add a song with chords, transpose it, tune the guitar, autoscroll while playing | Sheet, transpose, tuner, Perform autoscroll |
| `singer-songwriter` | Writes on guitar, voice memos | Record an idea from Home as fast as possible, turn it into a new song with a first lyric line | Recorder from Home, audio note to song, takes |
| `singer-karaoke` | Karaoke night, prepared | Add 3 songs, note a key change for one, put them in a setlist and open it | Song search, key note, setlists |

Each role's deliberate mistakes are in `roles.py`.

## Friction points to watch

These are guesses to confirm or rule out, not known bugs.

- Band and drummer language first (BPM, bars, click) makes her read the app as "not for me".
- Changing key should take one tap from the song itself.
- The paste-a-list flow on the setlist screen must be found without being told, and a numbered
  list must split correctly.
- Empty first screens: does the first-run tip get her to one song with lyrics in under a minute?
- A starting note with no instrument: is the tuner's drone findable as "give me my note"?
- A memo recorded from Home must attach to the right song.
- Choosing the vocalist role should bring her most-used features forward (owner decision,
  2026-12-15); today it is only a label.
- Perform one-handed: lyric size, autoscroll and next song in landscape.

## Running

See `scripts/clumsy_bot/README.md`. One device is enough:

```sh
uv run --no-project scripts/clumsy_bot/run_all.py --roles singers --follower emulator-5554 --no-seed
```
