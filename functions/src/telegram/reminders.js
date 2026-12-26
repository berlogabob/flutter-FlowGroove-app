/**
 * Event-driven and scheduled Telegram notifications for bands.
 *
 * Uses the gen-1 trigger/scheduler APIs (firebase-functions/v1) to match the
 * existing functions' deployment model.
 */
const functions = require("firebase-functions/v1");
const { db } = require("./config");
const {
  escapeMarkdown,
  notifyBandMembers,
} = require("./services/notifications");

/** Notify consented band members when a new setlist is created. */
exports.onBandSetlistCreated = functions.firestore
  .document("bands/{bandId}/setlists/{setlistId}")
  .onCreate(async (snap, context) => {
    const { bandId } = context.params;
    const data = snap.data() || {};
    const name = data.name || "Setlist";
    const text = `🎵 *New setlist:* ${name}\n\nOpen FlowGroove to view it.`;
    const notified = await notifyBandMembers(bandId, text);
    console.log(
      `onBandSetlistCreated: notified ${notified} member(s) in band ${bandId}`,
    );
  });

const HOUR = 60 * 60 * 1000;

// The app stores the clock time people typed and, next to it, the minutes that
// clock is ahead of UTC on that day. Entries saved by older app versions have no
// offset and are read as UTC.
const LEAD = 24 * HOUR;
// A gig with no time given: from 09:00 of the day before.
const DAY_ONLY_LEAD = 15 * HOUR;
// Clocks on Earth are at most this far behind and ahead of UTC.
const MAX_BEHIND = 12 * HOUR;
const MAX_AHEAD = 14 * HOUR;

/** The stored clock time as a Date; a value that names its zone keeps it. */
function parseStart(value, utcOffset) {
  const text = String(value);
  const zoneless = text.includes("T") && !/(Z|[+-]\d\d:?\d\d)$/.test(text);
  if (!zoneless) return new Date(text);
  const ahead = Number.isFinite(utcOffset) ? utcOffset * 60 * 1000 : 0;
  const valid = ahead >= -MAX_BEHIND && ahead <= MAX_AHEAD;
  return new Date(Date.parse(`${text}Z`) - (valid ? ahead : 0));
}

/** "Sat 18 Jul" and, unless the day alone is known, ", 19:00" as typed. */
function whenText(value, dayOnly) {
  const day = parseStart(String(value).slice(0, 10)).toLocaleDateString(
    "en-GB",
    { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" },
  );
  return dayOnly ? day : `${day}, ${String(value).slice(11, 16)}`;
}

/**
 * Sends one reminder per band entry and start time. The mark is kept apart from
 * the entry: the app rewrites whole documents and would drop a field on it.
 */
async function remindOnce({
  doc,
  value,
  utcOffset,
  dayOnly,
  place,
  text,
  now,
  notify,
}) {
  const collection = doc.ref.parent;
  const owner = collection.parent;
  if (!owner || owner.parent.id !== "bands") return;

  const start = parseStart(value, utcOffset);
  const lead = dayOnly ? DAY_ONLY_LEAD : LEAD;
  if (!(start >= now && start - now <= lead)) return;

  const mark = db
    .collection("telegramReminders")
    .doc(`${encodeURIComponent(doc.ref.path)}@${value}`);
  try {
    await mark.create({ sentAt: now.toISOString() });
  } catch (e) {
    if (e.code === 6) return; // already sent
    throw e;
  }

  const where = place ? ` at ${escapeMarkdown(place)}` : "";
  try {
    await notify(
      owner.id,
      `${text} is on ${whenText(value, dayOnly)}${where}.`,
    );
  } catch (e) {
    await mark.delete(); // the next run tries again
    console.error(`dailyEventReminder: ${doc.ref.path}:`, e.message);
  }
}

/**
 * Reminder about a day before a band gig or confirmed rehearsal. Runs hourly;
 * the name is kept so the deployed function is updated, not replaced.
 *
 * `eventDateTime` is written by the app as an ISO-8601 string, which sorts
 * chronologically, so string range bounds give a correct window. A gig with no
 * time is stored as exactly 00:00:00 of its day, one that starts at midnight as
 * 00:00:01.
 *
 * Requires Cloud Scheduler enabled on the project and a single-field index on
 * the `setlists` collection-group `eventDateTime` (Firestore prompts for it).
 */
exports.dailyEventReminder = functions.pubsub
  .schedule("every 1 hours")
  .onRun(() => runDailyEventReminder());

/** Core scan, injectable for tests: `notify(bandId, text)`, `now`. */
async function runDailyEventReminder({
  notify = notifyBandMembers,
  now = new Date(),
} = {}) {
  // Wide enough for every clock; remindOnce checks the real start.
  const from = new Date(now.getTime() - MAX_BEHIND);
  const to = new Date(now.getTime() + LEAD + MAX_AHEAD);

  const snap = await db
    .collectionGroup("setlists")
    .where("eventDateTime", ">=", from.toISOString().slice(0, -1))
    .where("eventDateTime", "<=", to.toISOString())
    .get();

  for (const doc of snap.docs) {
    const data = doc.data();
    const value = data.eventDateTime;
    await remindOnce({
      doc,
      value,
      utcOffset: data.eventUtcOffset,
      dayOnly: !/T(?!00:00:00(\.0+)?$)/.test(value),
      place: data.eventLocation,
      text: `⏰ *Reminder:* "${escapeMarkdown(data.name || "Event")}"`,
      now,
      notify,
    });
  }

  // Confirmed rehearsals starting within the window (#57). The confirmed
  // slot's startTime lives inside the candidateSlots array, so the window
  // check happens in code; confirmed rehearsals per band are few.
  const rehearsals = await db
    .collectionGroup("rehearsals")
    .where("status", "==", "confirmed")
    .get();

  for (const doc of rehearsals.docs) {
    const data = doc.data();
    const slot = (data.candidateSlots || []).find(
      (s) => s && s.id === data.confirmedSlotId,
    );
    if (!slot || !slot.startTime) continue;
    const title = escapeMarkdown(data.title || "Rehearsal");
    await remindOnce({
      doc,
      value: slot.startTime,
      utcOffset: slot.utcOffset,
      dayOnly: false,
      place: data.location,
      text: `🥁 *Rehearsal reminder:* "${title}"`,
      now,
      notify,
    });
  }

  await removeOldMarks(now);
  return null;
}

/**
 * A mark sent more than LEAD ago is for a start that has passed, which is never
 * reminded again. One small batch a run; the next hour takes the rest.
 */
async function removeOldMarks(now) {
  const old = await db
    .collection("telegramReminders")
    .where("sentAt", "<", new Date(now.getTime() - LEAD).toISOString())
    .limit(100)
    .get();
  const batch = db.batch();
  old.docs.forEach((doc) => batch.delete(doc.ref));
  await batch.commit();
}

exports.runDailyEventReminder = runDailyEventReminder;
