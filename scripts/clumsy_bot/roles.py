"""Tester roles for the clumsy-user bot.

Live-jam roles: docs/testing/live-jam-test-roles.md; their accounts exist only in the local
Firebase emulators (scripts/seed_live_jam_roles.js).
Solo-vocalist roles (singer-*): docs/testing/solo-vocalist-test-roles.md; each signs up as a
new user on a fresh install, so they need no seed data.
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


# ---- solo female vocalist, seven versions (docs/testing/solo-vocalist-test-roles.md) ----------

_SINGER_BASE = ("You are a woman who sings. You think in lyrics, key and feel, not in bars or BPM. "
                "You have little patience: if something is not obvious within a few taps, it is a finding. "
                "You have never used FlowGroove. Create an account with {email} and the password "
                f"{PASSWORD}. Report every screen that feels made for drummers or bands rather than for "
                "you, and every place where you had to guess. ")


def _singer(key, who, goal, mistakes):
    email = f"singer-{key}-{int(time.time())}@vocal.test"
    return dict(surface="app", fresh=True, group="singers",
                persona=_SINGER_BASE.format(email=email) + who, goal=goal, mistakes=mistakes)


SINGER_ROLES = {
    "singer-cover": _singer(
        "cover",
        "You sing covers at paid gigs. Your setlists live in your phone's notes as numbered lists.",
        ("Get a gig setlist called 'Christmas gig' into the app from your list: 1. Last Christmas, "
         "2. Jingle Bell Rock, 3. Let It Snow, 4. Feliz Navidad. Use the app's way of pasting or typing a "
         "list, not one song at a time, if you can find it. Then set 'Last Christmas' to the key of D for "
         "this gig only, and open the setlist the way you would on stage. Finish with done when the "
         "setlist is ready to perform."),
        ["Type the list with the numbers ('1. Last Christmas') and check that the numbers do not end up "
         "in the song titles.",
         "Look for the key on the song itself first, before finding it in the setlist."]),
    "singer-own": _singer(
        "own",
        "You write and sing your own songs and play short sets at open mics.",
        ("Add your own song 'Paper Moon Morning' with a few lines of lyrics and the parts Verse, Chorus, "
         "Verse, Chorus, Bridge, Chorus, in the key of A minor. Put it in a setlist called 'Open mic' and "
         "find how to export or share a lyric sheet. Finish with done when you have seen the export."),
        ["Save the song before adding lyrics, then try to find where to add them.",
         "Leave the artist empty (it is your own song) and see whether the app complains."]),
    "singer-student": _singer(
        "student",
        "You take vocal lessons on Sundays and want to remember what your teacher said.",
        ("Add the song 'Someone Like You' (Adele) that you are learning. Record a short audio note for it "
         "(the phone may record silence, that is fine), write your teacher's homework 'breathe before the "
         "chorus, soft onset', and mark the chorus as the part to practise. Finish with done when the "
         "homework and the recording are attached to the song."),
        ["Start the recorder from Home first, then try to attach the take to the song afterwards.",
         "Tap back in the middle of writing the homework and check whether the text is kept."]),
    "singer-teacher": _singer(
        "teacher",
        "You teach singing, one-to-one and a small group on Thursdays.",
        ("Create a group called 'Thursday vocal group', get its invite link or QR code, add the song "
         "'Hallelujah' (Leonard Cohen) for the group in the key of C, and schedule the weekly lesson on "
         "Thursday at 19:00. Finish with done when the group, the song and the lesson exist."),
        ["Look for 'group' or 'students' wording and report that the app says 'band'.",
         "Try to schedule the lesson from the song or the calendar before finding the right screen."]),
    "singer-instrument": _singer(
        "instrument",
        "You sing while playing your own acoustic guitar, alone, at home and at small gigs.",
        ("Add 'Wonderwall' (Oasis) with chords over the lyrics, move it into a key that suits you "
         "(two semitones down), tune your guitar with the app, and open the song so it scrolls by itself "
         "while you play. Finish with done when the song is scrolling."),
        ["Look for transpose on the edit screen before the song sheet.",
         "Open the tuner and try to get one reference note for your voice, not for the guitar."]),
    "singer-songwriter": _singer(
        "songwriter",
        "You write songs on guitar and catch ideas as voice memos before you forget them.",
        ("You just had an idea. Record it as fast as you can, starting from the home screen, then turn "
         "it into a new song with the working title 'Idea 15 December' and add the first line of lyrics "
         "'Cold light on the window'. Finish with done when the memo belongs to the new song. Count the "
         "taps from the home screen to recording and report it."),
        ["Look for a big record button first; report how many taps it really took.",
         "Record a second take and check which take the song keeps."]),
    "singer-karaoke": _singer(
        "karaoke",
        "You are going to karaoke with friends on Saturday and want to sound good on 3 songs.",
        ("Pick 3 songs and add them: 'I Will Survive' (Gloria Gaynor), 'Valerie' (Amy Winehouse), "
         "'Dancing Queen' (ABBA). Note for 'Valerie' that you sing it 2 semitones lower ('-2' on the "
         "machine). Put the 3 songs in a setlist called 'Karaoke Saturday' and open it to read on the "
         "phone. Finish with done when the setlist is open."),
        ["Search for a song with a typo ('Dancin Queen') and see what the app offers.",
         "Expect the app to have the lyrics already; report what happens when it does not."]),
}

ROLES.update(SINGER_ROLES)
