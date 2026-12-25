"""Tester roles for the clumsy-user bot, from docs/testing/live-jam-test-roles.md.

Accounts exist only in the local Firebase emulators (scripts/seed_live_jam_roles.js).
"""
import time

PASSWORD = "jam-test-1234"  # emulator-only test password, see the roles doc
NEWCOMER_EMAIL = f"newcomer-{int(time.time())}@jam.test"

ROLES = {
    "organizer": dict(
        surface="app",
        persona=("You are the band's organizer and play keys. You use FlowGroove often. "
                 f"If the app asks you to sign in, use organizer@jam.test / {PASSWORD}."),
        goal=("Start a live jam the others can follow: open the band 'Live Jam Test Band', its setlist "
              "'Jam night', open it in the metronome, tap 'Go live', look at the share sheet (link, QR), "
              "then start the click so the session is running. Leave it running: do NOT tap 'End'. "
              "Finish with done when the session is live and the click is playing on the metronome screen."),
        mistakes=[
            "Tap 'Go live' before any song is loaded (it starts a jam). Is it clear what happened?",
            "Close the share sheet, then try to find the link again.",
        ],
    ),
    "drummer": dict(
        surface="app",
        persona=("You are the band's drummer. You are in the band and use the app, but nobody told you "
                 "where the session is. You have no link. "
                 f"If the app asks you to sign in, use drummer@jam.test / {PASSWORD}."),
        goal=("The organizer is playing live right now. Find the running session inside the app and follow "
              "it: see the song, the current section and chords, and the beat. Turn the local click on and off."),
        mistakes=[
            "Tap 'Leave' by mistake, then try to get back into the session.",
            "Look for the session in the wrong place first (Songs, Bands) before finding it.",
        ],
    ),
    "outsider": dict(
        surface="web",
        persona=("You play guitar and use FlowGroove, but you are not in this band. A friend sent you a link "
                 f"in a chat. Your account: outsider@jam.test / {PASSWORD}."),
        goal=("Open YOUR LINK, sign in, and follow the live session: song, section, chords, beat. Also check "
              "that you cannot see the band's other songs or setlists, since you are not a member."),
        mistakes=[
            "Type the password wrong the first time.",
            "Reload or open the link a second time while already following.",
        ],
    ),
    "newcomer": dict(
        surface="web",
        persona=("You have never used FlowGroove and have no account. A friend sent you a link in a chat. "
                 f"Sign up with {NEWCOMER_EMAIL} and the password {PASSWORD}."),
        goal="Open YOUR LINK, get an account, and end up following the live session (song, section, beat).",
        mistakes=[
            "Tap 'Sign In' with the new email before having an account, and read the error.",
            "Type a different password in the confirm field, then fix it.",
        ],
    ),
}
