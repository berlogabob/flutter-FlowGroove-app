/**
 * /start welcome + the notifications question (consent_allow / consent_deny
 * callback actions). telegramConsent is what services/notifications.js checks.
 * The Telegram profile photo is intentionally NOT fetched here — it is imported
 * on demand by the `importTelegramAvatar` callable so the bot token is never
 * persisted to Firestore.
 */
const { db, admin, cleanUserId } = require("../config");
const { t, pickLang } = require("../i18n");
const { handleLink, askConsent } = require("./link");

/** The profile linked to this Telegram account, or null. */
async function findLinkedUser(ctx) {
  const snap = await db
    .collection("users")
    .where("telegramId", "==", ctx.from.id.toString())
    .limit(1)
    .get();
  return snap.empty ? null : snap.docs[0];
}

function register(bot) {
  bot.start(async (ctx) => {
    const lang = pickLang(ctx);
    const token = ctx.startPayload;

    await ctx.reply(t(lang, "start_welcome"), { parse_mode: "Markdown" });

    if (token) {
      await handleLink(ctx, cleanUserId(token)); // asks once linked
    } else if (await findLinkedUser(ctx)) {
      await askConsent(ctx);
    } else {
      await ctx.reply(t(lang, "consent_need_link"), { parse_mode: "Markdown" });
    }
  });

  bot.action("consent_allow", async (ctx) => {
    const lang = pickLang(ctx);
    const telegramUsername = ctx.from.username || ctx.from.first_name;

    try {
      const userDoc = await findLinkedUser(ctx);

      if (userDoc) {
        await userDoc.ref.update({
          telegramConsent: true,
          telegramConsentDate: admin.firestore.FieldValue.serverTimestamp(),
          telegramUsername: telegramUsername,
        });

        await ctx.answerCbQuery(t(lang, "consent_cb_accepted"));
        await ctx.reply(t(lang, "consent_done"), { parse_mode: "Markdown" });
      } else {
        await ctx.answerCbQuery(t(lang, "consent_cb_need_link"));
        await ctx.reply(t(lang, "consent_need_link"), { parse_mode: "Markdown" });
      }
    } catch (error) {
      console.error(`❌ consent_allow error for user ${ctx.from.id}:`, error);
      await ctx.answerCbQuery(t(lang, "consent_cb_error"));
      await ctx.reply(t(lang, "consent_error"));
    }
  });

  bot.action("consent_deny", async (ctx) => {
    const lang = pickLang(ctx);

    try {
      const userDoc = await findLinkedUser(ctx);

      if (userDoc) {
        await userDoc.ref.update({
          telegramConsent: false,
          telegramConsentDate: admin.firestore.FieldValue.delete(),
        });
      }

      await ctx.answerCbQuery(t(lang, "consent_denied_cb"));
      await ctx.reply(t(lang, "consent_denied"), { parse_mode: "Markdown" });
    } catch (error) {
      console.error(`❌ consent_deny error for user ${ctx.from.id}:`, error);
      await ctx.answerCbQuery(t(lang, "consent_cb_error"));
      await ctx.reply(t(lang, "consent_error"));
    }
  });
}

module.exports = { register };
