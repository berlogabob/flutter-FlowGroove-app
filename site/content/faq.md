---
title: "FAQ — FlowGroove Questions & Answers"
description: "Answers to common questions about FlowGroove — pricing, features, offline use, and more"
date: 2026-04-08
draft: false
tags: ["faq", "questions", "support"]
categories: ["support"]
summary: "Find answers to frequently asked questions about FlowGroove, the free rehearsal sync app for cover bands."
---

# Questions People Actually Ask Me

## The basics

### Is FlowGroove really free?

Yes — the core stuff is free, and it's staying that way for indie musicians.

I built this to fix my own band's mess. If it fixes yours too, great. There's a Ko-fi if you want to chip in for servers and coffee, but you never have to.

Here's what the free tier covers:

- Unlimited setlists
- Real-time sync across your devices
- BPM lookup by song title
- Offline mode
- Dark theme

### Who's behind this?

Just me. One developer who plays in cover bands.

The code, the design, the questionable color choices — all one person. My company, Sounding Doubts (Portugal), handles the legal side so I don't have to think about it.

Ten years in cover bands means I know the pain points firsthand. I lived every one of them.

### Does it work offline?

Yes. Your setlists are cached right on your device.

No signal at the venue? Doesn't matter — you can still read and edit everything. When you're back online, it syncs up on its own. No lost changes.

## Features

### How fast is the sync?

Fast enough that you won't notice the wait.

Change a song on your phone and it lands on the band's tablets about as quick as you can look up. It holds up fine on flaky venue WiFi and phone data too.

### Can I use it for my professional band?

Of course. Indie, semi-pro, full-time — it doesn't care. The free tier covers most bands; if you want to support the extras, that's what Ko-fi is for.

### What devices does it work on?

- Web browsers (Chrome, Safari, Firefox)
- Android phones & tablets
- iOS (coming — I'm sorting out the Developer License)
- Basically anything with a modern browser

### How does the BPM lookup work?

Type a song name and it pulls the BPM for you when a music database has it. The key you set yourself: no free source gives a reliable one.

It looks the data up from music databases (MusicBrainz for the match, Deezer for tempo). Tip: type the artist too — "light my fire the doors" — to pull the right recording to the top; a bare title turns up lots of same-named covers. When you accept a match it drops in tappable links to where the info came from — the MusicBrainz recording, the Spotify track, and searches for YouTube, chords and lyrics — and pulls in the lyrics, split into Verse/Chorus sections you can play from. Chords aren't fetched (no free source), but you can paste a ChordPro chart to fill them in. If any of this is ever unavailable, you can just type things in yourself — nothing ever blocks you.

## Support

### How can I support development?

A Ko-fi donation keeps the lights on:

[**Support the dev on Ko-fi**](https://ko-fi.com/flowgroove)

What I'm saving toward:

- 🎯 $50 — servers & coffee
- 🎯 $200 — the iOS Developer License

### I found a bug. What do I do?

Tell me on GitHub and I'll take a look:

[**Report a bug**](https://github.com/berlogabob/flutter-FlowGroove-app/issues)

Or just email me with the details. I usually reply within a day.

### Can I request a feature?

Please do — I genuinely like hearing what bands need:

[**Request a feature**](https://github.com/berlogabob/flutter-FlowGroove-app/issues)

I can't build everything, but I read every request and start with whatever helps the most bands.

## Privacy & legal

### What data do you collect?

Only what the app needs to work:

- Account info (email, name)
- Your setlists and songs
- Your practice history (metronome sessions — so your streak and logbook survive
  a new phone). Only you can see it.
- Anonymous usage analytics (via GA4) — on by default, switch it off in
  Settings ▸ Privacy

I don't sell data and I don't follow you around the web. The full [privacy policy is here](/privacy/).

### Is my data safe?

Your setlists live on Firebase (Google's cloud). That means:

- Encrypted in transit (HTTPS)
- Encrypted at rest
- Daily backups
- And one developer who actually notices when something breaks

### What's Sounding Doubts?

Sounding Doubts - Unipessoal Lda is my company, based in Amadora, Portugal (NIF: 518200736). It handles the legal and financial side so FlowGroove can be a real business instead of just a side project.

---

**Still stuck?** [**Email me**](mailto:hello@flowgroove.app) — I'll get back to you within a day.
