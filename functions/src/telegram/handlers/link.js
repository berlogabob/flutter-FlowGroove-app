/**
 * Account linking handlers: /link and /unlink, plus the shared handleLink
 * helper (also used by the /start deep-link flow).
 */
const { db, admin, cleanUserId } = require("../config");
const { t, pickLang } = require("../i18n");
const { consumeTelegramLinkToken } = require("../linkToken");

/** Asks whether the linked person wants notifications (answered in start.js). */
function askConsent(ctx) {
  const lang = pickLang(ctx);
  return ctx.reply(t(lang, "consent_question"), {
    reply_markup: {
      inline_keyboard: [
        [
          { text: t(lang, "btn_yes"), callback_data: "consent_allow" },
          { text: t(lang, "btn_no"), callback_data: "consent_deny" },
        ],
      ],
    },
    parse_mode: "Markdown",
  });
}

/**
 * Links the caller's Telegram account to the FlowGroove user that minted
 * [token] (createTelegramLinkToken), then asks about notifications. A bare uid
 * is NOT accepted.
 */
async function handleLink(ctx, token) {
  const lang = pickLang(ctx);
  const telegramId = ctx.from.id.toString();

  try {
    const existingLink = await db
      .collection("users")
      .where("telegramId", "==", telegramId)
      .limit(1)
      .get();

    if (!existingLink.empty) {
      await ctx.reply(t(lang, "link_already"), { parse_mode: "Markdown" });
      return;
    }

    const userId = await consumeTelegramLinkToken(token);
    if (!userId) {
      await ctx.reply(t(lang, "link_error"), { parse_mode: "Markdown" });
      return;
    }
    const userDoc = await db.collection("users").doc(userId).get();

    if (!userDoc.exists) {
      await ctx.reply(t(lang, "link_not_found", { userId }), {
        parse_mode: "Markdown",
      });
      return;
    }

    // Many people have no username or last name; Firestore refuses undefined.
    await userDoc.ref.update({
      telegramId: telegramId,
      telegramUsername: ctx.from.username || null,
      telegramFirstName: ctx.from.first_name || null,
      telegramLastName: ctx.from.last_name || null,
      telegramLinkedAt: admin.firestore.FieldValue.serverTimestamp(),
      telegramConsent: false, // until the question below is answered
    });

    await ctx.reply(t(lang, "link_done"), { parse_mode: "Markdown" });

    console.log(`✅ User ${userId} linked to Telegram ${telegramId}`);
  } catch (error) {
    console.error(`❌ linking failed for Telegram ${telegramId}:`, error);
    await ctx.reply(t(lang, "link_error"), { parse_mode: "Markdown" });
    return;
  }

  await askConsent(ctx);
}

function register(bot) {
  bot.command("link", async (ctx) => {
    const lang = pickLang(ctx);
    const token = ctx.message.text.split(" ")[1];

    if (!token) {
      await ctx.reply(t(lang, "link_usage"), { parse_mode: "Markdown" });
      return;
    }

    await handleLink(ctx, cleanUserId(token));
  });

  bot.command("unlink", async (ctx) => {
    const lang = pickLang(ctx);
    const telegramId = ctx.from.id.toString();

    const userSnapshot = await db
      .collection("users")
      .where("telegramId", "==", telegramId)
      .limit(1)
      .get();

    if (userSnapshot.empty) {
      await ctx.reply(t(lang, "unlink_not_linked"));
      return;
    }

    await userSnapshot.docs[0].ref.update({
      telegramId: admin.firestore.FieldValue.delete(),
      telegramUsername: admin.firestore.FieldValue.delete(),
      telegramFirstName: admin.firestore.FieldValue.delete(),
      telegramLastName: admin.firestore.FieldValue.delete(),
      telegramLinkedAt: admin.firestore.FieldValue.delete(),
      telegramConsent: admin.firestore.FieldValue.delete(),
      telegramConsentDate: admin.firestore.FieldValue.delete(),
    });

    await ctx.reply(t(lang, "unlink_done"));
  });
}

module.exports = { register, handleLink, askConsent };
