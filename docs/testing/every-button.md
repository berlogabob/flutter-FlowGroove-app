# The every-button test

Presses every button, holds every button that can be held and types into every field, on the made-up band of the design renders. No phone, no login, no network.

```bash
dart run button_walk test /tmp/buttons
```

About 3 minutes. Read `/tmp/buttons/report.md`: errors with the press before them, what was not pressed, which pages were never seen, and buttons that a screen reader can't press or name. `numbers.json` has the numbers; `--against <earlier folder>` names what is new.

A plain `flutter test` skips it.

- `test/every_button_test.dart` is the connector: how the app starts, its made-up data, and the places that no button leads to. A page under "Pages never seen" usually needs more data there.
- `button_walk.json` says which classes are pages.
- The walk itself is the package [button_walk](https://github.com/anthorum/anthorum/tree/main/packages/button_walk), shared with another app.

Not covered: real sound, the microphone, the keyboard and speed; those need a phone. Saving to Firebase is replaced by stand-ins.

## Reviews by people

```bash
dart run button_walk daily /tmp/bw-daily --model claude:sonnet --questions 40
```

The walk once more, with a picture of every page. Code measures them (names, contrast, size, cut text), then a model looks at them as the package's roles and as the people in `test/personas`: the organizer, the drummer and the newcomer of [live-jam-test-roles.md](live-jam-test-roles.md). The pictures are uploaded, so only the made-up band may be on them. When the model's limit stops a run, the same command with `--again` goes on from there.

Check each finding in the code. `test/personas/known.json` keeps the verdicts, so a false one isn't reported again. The test font draws some small letters as blocks: contrast findings on small chips are often false.

## Newcomers

```bash
dart run button_walk newcomer add /tmp/bw-newcomer/add-hurried --as hurried
dart run button_walk newcomer report /tmp/bw-newcomer
```

A model gets a job in a person's words (`test/newcomer/jobs.yaml`: `add`, `setlist`, `live`, `link`, `beat`) and sees nothing but the screen. Use `hurried`, `beginner` and `screen_reader` at least. `test/newcomer_test.dart` is the connector; whether the job is done is read from the app's data, not from what the player says.

## Feature maps

`test/features/*.yaml` list what a person expects to do with songs, setlists and a live session, written before looking at the code. `test/feature_maps_test.dart` checks them in a plain `flutter test`. What is missing today stands under `known_gaps`; when it is built, the test asks to take it out there.
