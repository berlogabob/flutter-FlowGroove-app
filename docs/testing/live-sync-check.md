# Live session: do the clicks sound together?

One person, one recording per test. **Pass mark: in 95 % of the beats the clicks are within 30 ms.**

## What you need

- A host and followers: two Android phones, an iPhone with Safari, a laptop with a browser.
- A separate recorder (a second laptop, a voice recorder or a spare phone). It only records.
- A quiet room.

## Set up

1. Sign in on the devices. Turn off battery saving, calls and notifications.
2. Start a live session on the host and join it on the other devices. Set 120 BPM and start the click.
3. Put all devices at the same distance from the recorder, 20 to 30 cm. 34 cm of extra distance is 1 ms.
4. Set the volumes so that all clicks sound about equally loud.
5. Record in wav (16-bit) if you can. An m4a file also works when ffmpeg is installed.

## The recordings

Start with two devices (the host and one follower) and change the follower each time.
Then record all of them together.

| Run | Sound of the follower | Length | Screen |
|---|---|---|---|
| 1 | speaker | 10 min | on |
| 2 | cable to a small speaker | 10 min | on |
| 3 | Bluetooth speaker | 10 min | on |
| 4 | speaker | 60 min | on |
| 5 | speaker | 10 min | off after the first minute |

With a Bluetooth speaker, first set the sound delay for it in the app (the tap test).
For iPhone Safari with the screen off, silence is a fault: write it down.

## Measure

    uv run tools/click_skew.py run1.wav
    uv run tools/click_skew.py all.wav --devices 4

It prints the median gap, the 95 % gap, the largest gap and the drift over time, then PASS or FAIL.

- `CHECK` means many beats did not have one click from every device. Listen to the file.
  Clicks closer than 4 ms read as one: if you hear every device, the run is good.
  If a device is silent or an echo is heard, record again.
- A drift that keeps growing in the 60-minute run is a fault, even below 30 ms.

## Write down

Date, app version, the devices, the run number and the printed lines.
