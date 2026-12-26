/**
 * HTTPS entry point for the Telegram bot webhook. Telegram POSTs updates here;
 * GET returns a health-check string.
 *
 * Security: TELEGRAM_WEBHOOK_SECRET is required. Every POST must carry a
 * matching `X-Telegram-Bot-Api-Secret-Token` header (Telegram sends this when
 * the webhook is registered with `secret_token`). The check fails closed: with
 * no secret configured every POST gets 401 and the bot stays silent.
 */
const functions = require("firebase-functions");
const { defineString } = require("firebase-functions/params");

// Default "" only keeps deploy from prompting for it. The bot does not work
// until a real value is configured (see above).
const TELEGRAM_WEBHOOK_SECRET = defineString("TELEGRAM_WEBHOOK_SECRET", {
  default: "",
});

function getConfiguredSecret() {
  try {
    return TELEGRAM_WEBHOOK_SECRET.value() || null;
  } catch (e) {
    return null;
  }
}

// Lazily required so tests (and module load / deploy-time analysis) don't
// instantiate the real Telegraf bot, which needs TELEGRAM_BOT_TOKEN.
function defaultBot() {
  return require("./bot").bot;
}

/**
 * Builds the webhook onRequest handler. Dependencies are injectable for testing;
 * production uses the configured secret and the real bot.
 */
function makeTelegramWebhook({ getBot, getSecret } = {}) {
  return functions.https.onRequest(async (req, res) => {
    if (req.method === "GET") {
      res.status(200).send("FlowGroove Bot 🤖");
      return;
    }
    if (req.method !== "POST") {
      res.status(405).send("Method Not Allowed");
      return;
    }

    const secret = (getSecret || getConfiguredSecret)();
    // Fail closed: an unset secret means nobody can prove they are Telegram.
    const provided = req.get("X-Telegram-Bot-Api-Secret-Token");
    if (!secret || provided !== secret) {
      res.status(401).send("Unauthorized");
      return;
    }

    const bot = (getBot || defaultBot)();
    await bot.handleUpdate(req.body, res);
  });
}

exports.makeTelegramWebhook = makeTelegramWebhook;
exports.telegramWebhook = makeTelegramWebhook();
