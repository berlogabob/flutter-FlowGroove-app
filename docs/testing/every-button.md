# The every-button test

Presses every button, holds every button that can be held and types into every field, on the made-up band of the design renders. No phone, no login, no network.

```bash
dart run button_walk test /tmp/buttons
```

About 3 minutes. Read `/tmp/buttons/report.md`: errors with the press before them, what was not pressed, which pages were never seen, and buttons that a screen reader can't press or name. `numbers.json` has the numbers; `--against <earlier folder>` names what is new.

A plain `flutter test` skips it.

- `test/every_button_test.dart` is the connector: how the app starts, its made-up data, and the places that no button leads to. A page under "Pages never seen" usually needs more data there.
- `button_walk.json` says which classes are pages.
- The walk itself is the package [button_walk](https://github.com/berlogabob/TypstSeq/tree/main/packages/button_walk), shared with another app.

Not covered: real sound, the microphone, the keyboard and speed; those need a phone. Saving to Firebase is replaced by stand-ins.
