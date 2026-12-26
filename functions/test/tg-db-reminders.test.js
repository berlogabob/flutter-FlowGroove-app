const assert = require("node:assert/strict");
const admin = require("firebase-admin");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG =
  process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });

const { runDailyEventReminder } = require("../src/telegram/reminders");
const db = admin.firestore();

async function clearAll() {
  const marks = await db.collection("telegramReminders").get();
  await Promise.all(marks.docs.map((x) => x.ref.delete()));
  for (const name of ["bands"]) {
    const snap = await db.collection(name).get();
    for (const d of snap.docs) {
      for (const sub of ["setlists", "rehearsals"]) {
        const subSnap = await d.ref.collection(sub).get();
        await Promise.all(subSnap.docs.map((x) => x.ref.delete()));
      }
      await d.ref.delete();
    }
  }
}

describe("runDailyEventReminder (#57)", function () {
  this.timeout(20000);
  beforeEach(clearAll);
  after(clearAll);

  const now = new Date("2026-07-16T12:00:00Z");
  const inTwelveHours = new Date("2026-07-17T00:00:00Z").toISOString();
  const inTwoDays = new Date("2026-07-18T12:00:00Z").toISOString();

  it("notifies for a confirmed rehearsal within 24h, skips others", async () => {
    await db.collection("bands").doc("b1").set({ memberUids: [] });
    const rehearsals = db.collection("bands").doc("b1").collection("rehearsals");

    await rehearsals.doc("r-soon").set({
      title: "Full run-through",
      location: "Garage",
      status: "confirmed",
      confirmedSlotId: "s1",
      candidateSlots: [
        { id: "s1", startTime: inTwelveHours, endTime: inTwelveHours },
      ],
    });
    await rehearsals.doc("r-later").set({
      title: "Next week",
      status: "confirmed",
      confirmedSlotId: "s1",
      candidateSlots: [{ id: "s1", startTime: inTwoDays, endTime: inTwoDays }],
    });
    await rehearsals.doc("r-collecting").set({
      title: "Still voting",
      status: "collecting",
      candidateSlots: [
        { id: "s1", startTime: inTwelveHours, endTime: inTwelveHours },
      ],
    });

    const sent = [];
    await runDailyEventReminder({
      now,
      notify: async (bandId, text) => sent.push({ bandId, text }),
    });

    assert.equal(sent.length, 1);
    assert.equal(sent[0].bandId, "b1");
    assert.match(sent[0].text, /Rehearsal reminder/);
    assert.match(sent[0].text, /Full run-through/);
    assert.match(sent[0].text, /Garage/);
  });

  it("still notifies for setlist events within 24h", async () => {
    await db.collection("bands").doc("b2").set({ memberUids: [] });
    await db
      .collection("bands")
      .doc("b2")
      .collection("setlists")
      .doc("sl1")
      .set({ name: "Club gig", eventDateTime: inTwelveHours });

    const sent = [];
    await runDailyEventReminder({
      now,
      notify: async (bandId, text) => sent.push({ bandId, text }),
    });

    assert.equal(sent.length, 1);
    assert.match(sent[0].text, /Club gig/);
  });

  it("ignores rehearsals whose confirmed slot is missing", async () => {
    await db.collection("bands").doc("b3").set({ memberUids: [] });
    await db
      .collection("bands")
      .doc("b3")
      .collection("rehearsals")
      .doc("r-broken")
      .set({
        title: "Broken",
        status: "confirmed",
        confirmedSlotId: "nope",
        candidateSlots: [
          { id: "s1", startTime: inTwelveHours, endTime: inTwelveHours },
        ],
      });

    const sent = [];
    await runDailyEventReminder({
      now,
      notify: async (bandId, text) => sent.push({ bandId, text }),
    });
    assert.equal(sent.length, 0);
  });

  const HOUR = 60 * 60 * 1000;

  /** Runs every hour from `from` to `to`; returns what was sent and when. */
  async function hourly(from, to) {
    const sent = [];
    for (let t = Date.parse(from); t <= Date.parse(to); t += HOUR) {
      await runDailyEventReminder({
        now: new Date(t),
        notify: async (bandId, text) => sent.push({ t, bandId, text }),
      });
    }
    return sent;
  }

  const band = () => db.collection("bands").doc("b4");

  it("reminds a UTC+3 band once, inside the 24 hours before its start", async () => {
    await band().set({ memberUids: [] });
    // The app stores the clock time of the band, with no zone.
    await band().collection("setlists").doc("sl1").set({
      name: "Club_gig",
      eventDateTime: "2026-07-18T19:00:00.000",
      eventLocation: "Blue *Room*",
    });
    await band().collection("rehearsals").doc("r1").set({
      title: "Run-through",
      location: "Garage",
      status: "confirmed",
      confirmedSlotId: "s1",
      candidateSlots: [{ id: "s1", startTime: "2026-07-18T19:00:00.000" }],
    });

    const sent = await hourly("2026-07-16T00:00:00Z", "2026-07-19T00:00:00Z");

    const start = Date.parse("2026-07-18T19:00:00+03:00");
    assert.equal(sent.length, 2);
    for (const { t, text } of sent) {
      assert.ok(t < start && t >= start - 24 * HOUR, new Date(t).toISOString());
      assert.match(text, /18 Jul/);
      assert.match(text, /19:00/);
    }
    const gig = sent.find((m) => m.text.includes("gig")).text;
    assert.ok(gig.includes("Club\\_gig"), gig);
    assert.ok(gig.includes("Blue \\*Room\\*"), gig);
  });

  for (const { zone, minutes } of [
    { zone: "-08:00", minutes: -480 },
    { zone: "+05:30", minutes: 330 },
    { zone: "+13:00", minutes: 780 },
  ]) {
    it(`reminds a UTC${zone} band by its own clock`, async () => {
      await band().set({ memberUids: [] });
      const typed = "2026-07-18T19:00:00.000";
      const setlists = band().collection("setlists");
      await setlists.doc("timed").set({
        name: "Club gig",
        eventDateTime: typed,
        eventUtcOffset: minutes,
      });
      await setlists.doc("day").set({
        name: "Festival",
        eventDateTime: "2026-07-18T00:00:00.000",
        eventUtcOffset: minutes,
      });
      await band().collection("rehearsals").doc("r1").set({
        title: "Run-through",
        status: "confirmed",
        confirmedSlotId: "s1",
        candidateSlots: [{ id: "s1", startTime: typed, utcOffset: minutes }],
      });

      const sent = await hourly("2026-07-16T00:00:00Z", "2026-07-20T00:00:00Z");

      assert.equal(sent.length, 3);
      const wait = (name) => {
        const { t } = sent.find((m) => m.text.includes(name));
        const day = name === "Festival" ? "00:00" : "19:00";
        return (Date.parse(`2026-07-18T${day}:00${zone}`) - t) / HOUR;
      };
      for (const name of ["Club gig", "Run-through"]) {
        assert.ok(wait(name) > 23 && wait(name) <= 24, `${name} ${wait(name)}`);
      }
      assert.ok(wait("Festival") > 14 && wait("Festival") <= 15);
    });
  }

  it("says the day only for a gig with no time, the daytime before", async () => {
    await band().set({ memberUids: [] });
    await band().collection("setlists").doc("sl1").set({
      name: "Festival",
      eventDateTime: "2026-07-18T00:00:00.000",
    });

    const sent = await hourly("2026-07-16T00:00:00Z", "2026-07-19T00:00:00Z");

    assert.equal(sent.length, 1);
    assert.equal(new Date(sent[0].t).toISOString(), "2026-07-17T09:00:00.000Z");
    assert.match(sent[0].text, /18 Jul/);
    assert.doesNotMatch(sent[0].text, /\d\d:\d\d/);
  });

  it("shows midnight for a gig that starts at midnight", async () => {
    await band().set({ memberUids: [] });
    await band().collection("setlists").doc("sl1").set({
      name: "Night set",
      eventDateTime: "2026-07-18T00:00:01.000",
    });

    const sent = await hourly("2026-07-16T00:00:00Z", "2026-07-19T00:00:00Z");

    assert.equal(sent.length, 1);
    assert.match(sent[0].text, /00:00/);
  });

  it("reminds again when the gig moves, and retries a failed send", async () => {
    await band().set({ memberUids: [] });
    const gig = band().collection("setlists").doc("sl1");
    await gig.set({ name: "Moved", eventDateTime: inTwelveHours });
    const sent = [];
    const notify = async (bandId, text) => sent.push(text);

    await runDailyEventReminder({
      now,
      notify: async () => {
        throw new Error("down");
      },
    });
    await runDailyEventReminder({ now, notify });
    await runDailyEventReminder({ now, notify });
    assert.equal(sent.length, 1);

    await gig.update({ eventDateTime: "2026-07-17T06:00:00.000" });
    await runDailyEventReminder({ now, notify });
    assert.equal(sent.length, 2);
  });

  it("removes the marks of events that are over, a batch a run", async () => {
    const marks = db.collection("telegramReminders");
    const sentAt = (hoursAgo) =>
      new Date(now.getTime() - hoursAgo * HOUR).toISOString();
    for (let i = 0; i < 101; i++) {
      await marks.doc(`old${i}`).set({ sentAt: sentAt(25) });
    }
    await marks.doc("fresh").set({ sentAt: sentAt(23) });
    const run = () => runDailyEventReminder({ now, notify: async () => {} });

    await run();
    assert.equal((await marks.get()).size, 2);
    await run();
    assert.deepEqual((await marks.get()).docs.map((d) => d.id), ["fresh"]);
  });
});
