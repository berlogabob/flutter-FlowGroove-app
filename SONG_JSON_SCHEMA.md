# FlowGroove Song JSON — schema v1

The stable import/export format that the in-app JSON import, the AI prompt
templates (#73), and the MCP tools (#74) all write against. Implementations
that MUST stay in sync with this document:

- Dart: `lib/services/json/song_json_codec.dart` (`SongJsonCodec`)
- Server: `functions/src/mcp/song_schema.js` (`validateSong`)
- Prompt: `lib/services/json/song_ai_prompt.dart` (`songImportPrompt`)
- CSV columns: `lib/services/csv/song_csv_schema.dart` (`SongCsvSchema`)

The list of fields and limits is `song_fields.json`. A new field of
`lib/models/song.dart` goes there first; the tests on both sides then fail until
every one of the places above has it.

## Envelope

```json
{
  "schemaVersion": 1,
  "songs": [ { "title": "…", "artist": "…" } ]
}
```

For convenience, `SongJsonCodec.parse` also accepts a bare song array or a
single bare song object. An unknown `schemaVersion` produces a warning and a
best-effort import, not a failure.

## Song fields

| Field | Type | Rules |
|---|---|---|
| `title` | string | **required**, non-empty |
| `artist` | string | optional |
| `originalKey`, `ourKey` | string | matches `^[A-G][#b]?m?$` — e.g. `C`, `G#`, `Am`, `Bbm`; invalid → field error |
| `originalBPM`, `ourBPM` | integer | 1–400; invalid → field error |
| `capo` | integer | the fret the capo sits on, 0–12; 0 means no capo; the chords stay as written |
| `notes` | string | free text |
| `tags` | string[] | non-strings dropped |
| `spotifyUrl` | string | must be a valid URL |
| `links` | object[] | `{ "url", "type"?, "title"? }` per `Link.toJson`; `type` defaults to `other`; url-less entry dropped, invalid url → error (client import) |
| `youtubeUrl` | string | MCP only — convenience alias folded into `links` as `{ type: "youtube_original", url }` |
| `sections` | object[] | see below |
| `spotifyId`, `musicbrainzId`, `isrc`, `album` | string | provenance/identity, passed through |
| `deezerId` | string | passed through |
| `durationMs` | integer | length in milliseconds, above 0; 0 counts as "not known" |
| `accentBeats` | integer | beats per bar, 1–64 (the metronome plays up to 12); default 4 |
| `regularBeats` | integer | subdivisions per beat, 1–64 (the metronome plays up to 12); default 1 |
| `beatModes` | object | the metronome pattern, `{ "beat-subdivision": mode }` counted from 0, e.g. `{ "0-0": "accent", "1-0": "silent" }`; mode is `normal`, `accent` or `silent`; rows of modes are read too |
| `defaultTuningPresetId` | string | the tuner preset of the song |
| `variantType`, `variantOf` | string | `live`, `acoustic`, …, and the id of the song it is a version of |
| `id` | string | accepted on input but a fresh id is always generated |

Unknown fields are ignored with a warning naming them.

## Section shape

```json
{
  "name": "Verse 1",
  "duration": 4,
  "notes": "palm-muted",
  "chordChart": "[Am]Twinkle [F]little [C]star",
  "colorValue": 4283215696,
  "id": "optional — regenerated if absent"
}
```

- `name` defaults to `"Section"`, `duration` (bars, int) defaults to 1.
- `chordChart` is **ChordPro**: lyric lines with the chord in square brackets
  immediately before its syllable. Directives are not expected inside
  `chordChart` (section identity lives in `name`).

## Error model

`SongJsonCodec.parse` returns `SongParseResult`: `successful` (parsed songs),
`errors` (per-song, field-level; a song with a missing title is skipped),
`warnings` (unknown fields, unknown schemaVersion). The server-side
`validateSong` mirrors the same rules and rejects writes that fail them.
