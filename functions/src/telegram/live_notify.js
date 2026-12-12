/**
 * Telegram ping when a band event goes live: the organizer started a live
 * session from a band setlist and the app linked it (setEventLive writes
 * eventPublication/live). Every consented, Telegram-linked band member except
 * the host gets the follow link, so they can join without asking for it.
 *
 * Gen-1 Firestore trigger (firebase-functions/v1), matching reminders.js.
 */
const functions = require("firebase-functions/v1");
const { db } = require("./config");
const { notifyBandMembers } = require("./services/notifications");

const LIVE_ORIGIN = "https://app.flowgroove.app";

/** Telegram legacy Markdown: escape the characters that start formatting. */
function escapeMarkdown(text) {
  return String(text).replace(/([_*`[])/g, "\\$1");
}

function liveText({ setlistName, bandName, hostName, sessionId }) {
  const who = hostName ? `${escapeMarkdown(hostName)} is live` : "Live now";
  const what = [setlistName, bandName].filter(Boolean).map(escapeMarkdown).join(" · ");
  const url = `${LIVE_ORIGIN}/#/live?s=${encodeURIComponent(sessionId)}`;
  return `🔴 *${who}*${what ? `: ${what}` : ""}\n\n[Follow along](${url})`;
}

/**
 * Sends the ping for one publication write. Pings only when a session is newly
 * linked: not when the link is cleared, nor when the same session is rewritten.
 *
 * @returns {Promise<number>} how many members were notified
 */
async function runEventLiveLinked({ bandId, setlistId, before, after, send }) {
  if (!after || !after.sessionId) return 0;
  if (before && before.sessionId === after.sessionId) return 0;
  const [band, setlist] = await Promise.all([
    db.collection("bands").doc(bandId).get(),
    db.collection("bands").doc(bandId).collection("setlists").doc(setlistId).get(),
  ]);
  if (!band.exists) return 0;
  const host = (band.data().members || []).find((m) => m && m.uid === after.hostUid);
  const text = liveText({
    setlistName: setlist.exists ? setlist.data().name || "" : "",
    bandName: band.data().name || "",
    hostName: (host && host.displayName) || "",
    sessionId: after.sessionId,
  });
  return notifyBandMembers(bandId, text, { exceptUid: after.hostUid, send });
}

exports.onEventLiveLinked = functions.firestore
  .document("bands/{bandId}/setlists/{setlistId}/eventPublication/{docId}")
  .onWrite(async (change, context) => {
    const { bandId, setlistId, docId } = context.params;
    if (docId !== "live") return null;
    const notified = await runEventLiveLinked({
      bandId,
      setlistId,
      before: change.before.exists ? change.before.data() : null,
      after: change.after.exists ? change.after.data() : null,
    });
    if (notified) console.log(`onEventLiveLinked: notified ${notified} member(s) in band ${bandId}`);
    return null;
  });

exports.runEventLiveLinked = runEventLiveLinked;
exports.liveText = liveText;
