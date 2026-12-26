/**
 * Outbound Telegram notifications (used by triggers/scheduled functions and the
 * share callable). Uses a lazily-created Telegram client so importing this
 * module does not require the bot token until a message is actually sent.
 */
const { db, TELEGRAM_BOT_TOKEN } = require("../config");

let _client;
function telegramClient() {
  // Required lazily so importing this module (pulled in transitively on every
  // cold start via share/reminders) doesn't load the telegraf framework until a
  // message is actually sent.
  if (!_client) {
    const { Telegram } = require("telegraf");
    _client = new Telegram(TELEGRAM_BOT_TOKEN.value());
  }
  return _client;
}

/**
 * Telegram legacy Markdown: escape the characters that start formatting. Every
 * value people typed goes through this. Put it outside `*bold*`: a backslash
 * does not escape inside an entity.
 */
function escapeMarkdown(text) {
  return String(text).replace(/([_*`[])/g, "\\$1");
}

/**
 * Sends a Markdown message to a Telegram chat id. A text Telegram cannot parse
 * is sent again as plain text: an unformatted message beats a lost one.
 */
async function sendToUser(telegramId, text) {
  try {
    return await telegramClient().sendMessage(telegramId, text, {
      parse_mode: "Markdown",
    });
  } catch (e) {
    if (!/can't parse entities/i.test(e.message)) throw e;
    return telegramClient().sendMessage(telegramId, text);
  }
}

/**
 * Notifies every consented, Telegram-linked member of a band.
 *
 * Reads member uids from the band doc, then each user's telegramId /
 * telegramConsent. Failures for individual members are logged and skipped.
 *
 * @param {object} [opts]
 * @param {string} [opts.exceptUid] - uid to skip (e.g. the actor)
 * @param {function} [opts.send] - injectable send(telegramId, text) for testing
 * @returns {Promise<number>} how many members were notified
 */
async function notifyBandMembers(bandId, text, { exceptUid, send } = {}) {
  const deliver = send || sendToUser;
  const bandDoc = await db.collection("bands").doc(bandId).get();
  if (!bandDoc.exists) return 0;

  const memberUids = bandDoc.data().memberUids || [];
  let notified = 0;

  for (const uid of memberUids) {
    if (uid === exceptUid) continue;
    const userDoc = await db.collection("users").doc(uid).get();
    if (!userDoc.exists) continue;
    const user = userDoc.data();
    if (user.telegramId && user.telegramConsent === true) {
      try {
        await deliver(user.telegramId, text);
        notified++;
      } catch (e) {
        console.error(`notifyBandMembers: failed for uid ${uid}:`, e.message);
      }
    }
  }

  return notified;
}

/**
 * Notifies every consented, Telegram-linked user in an explicit uid list
 * (e.g. a rehearsal's invited members, rather than the whole band).
 *
 * @param {string[]} uids
 * @param {object} [opts]
 * @param {string} [opts.exceptUid] - uid to skip (e.g. the actor)
 * @param {function} [opts.send] - injectable send(telegramId, text) for testing
 * @returns {Promise<number>} how many users were notified
 */
async function notifyUids(uids, text, { exceptUid, send } = {}) {
  const deliver = send || sendToUser;
  let notified = 0;

  for (const uid of uids) {
    if (uid === exceptUid) continue;
    const userDoc = await db.collection("users").doc(uid).get();
    if (!userDoc.exists) continue;
    const user = userDoc.data();
    if (user.telegramId && user.telegramConsent === true) {
      try {
        await deliver(user.telegramId, text);
        notified++;
      } catch (e) {
        console.error(`notifyUids: failed for uid ${uid}:`, e.message);
      }
    }
  }

  return notified;
}

module.exports = {
  escapeMarkdown,
  sendToUser,
  notifyBandMembers,
  notifyUids,
  telegramClient,
};
