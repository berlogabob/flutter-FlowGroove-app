/**
 * Tiny i18n helper for the Telegram bot.
 *
 * Strings live in the `ru` (default) and `en` tables. `t(lang, key, vars)`
 * interpolates {placeholders} and falls back to Russian when a key or language
 * is missing. `pickLang(ctx)` chooses the language from the Telegram client's
 * `language_code` (English clients get English; everything else gets Russian).
 */
const DEFAULT_LANG = "ru";

const STRINGS = {
  ru: {
    start_welcome:
      "👋 *Привет! Я FlowGroove бот.*\n\nПомогу привязать Telegram к FlowGroove и буду присылать новости ваших групп.\n\nЕсть вопросы? Просто напишите сюда.",
    consent_question:
      "🔔 *Уведомления*\n\nПрисылать сюда уведомления ваших групп: репетиции, сетлисты, концерты?",
    btn_yes: "✅ Да",
    btn_no: "❌ Нет",
    consent_done:
      "✅ *Готово!*\n\nУведомления ваших групп будут приходить сюда.\n\nФото можно импортировать в приложении: Profile → Avatar → Use Telegram Photo.\n\nЕсть вопросы? Пишите в поддержку!",
    consent_need_link:
      "⚠️ *Сначала привяжите аккаунт*\n\nОткройте приложение FlowGroove → Profile → Link Telegram.",
    consent_cb_accepted: "✅ Принято!",
    consent_cb_need_link: "⚠️ Сначала привяжите аккаунт",
    consent_error: "❌ Ошибка. Попробуйте позже.",
    consent_cb_error: "❌ Error",
    consent_denied_cb: "❌ Отказано",
    consent_denied:
      "❌ *Понял*\n\nУведомления присылать не будем.\n\nЕсли передумаете - напишите /start",
    link_usage:
      "🔗 *Как привязать аккаунт*\n\nОткройте приложение FlowGroove → Profile → Link Telegram.",
    link_already:
      "⚠️ *Уже привязан*\n\nTelegram уже привязан к аккаунту.\n\n/unlink чтобы отвязать.",
    link_not_found:
      "❌ *Не найден*\n\nАккаунт `{userId}` не найден.\n\nВойдите в приложение FlowGroove и снова нажмите Link Telegram.",
    link_done: "✅ *Готово!*\n\nTelegram привязан к FlowGroove.",
    link_error:
      "❌ *Ошибка*\n\nНе получилось привязать. Откройте приложение FlowGroove → Profile → Link Telegram и попробуйте ещё раз.",
    unlink_not_linked: "❌ Telegram не привязан к FlowGroove.",
    unlink_done: "✅ Telegram отвязан от FlowGroove.",
    help_text:
      "📖 *Команды:*\n\n/start - Начать, включить или выключить уведомления\n/link - Как привязать аккаунт\n/unlink - Отвязать\n/status - Статус\n/help - Эта справка\n\nПривязать аккаунт: приложение FlowGroove → Profile → Link Telegram.\n\nВопросы? Пишите в поддержку!",
    status_not_linked:
      "❌ *Не привязан*\n\nОткройте приложение FlowGroove → Profile → Link Telegram.",
    status_ok:
      "✅ *Статус*\n\nID: `{id}`\nИмя: {name}\nEmail: {email}\nTelegram: привязан",
    support_not_configured:
      "⚠️ Поддержка не настроена. Пишите @flowgroove_support",
    support_sent: "✅ Отправлено в поддержку. Ответим скоро!",
    support_error: "❌ Ошибка отправки. Попробуйте позже.",
    cmd_start: "Начать",
    cmd_link: "Привязать аккаунт",
    cmd_unlink: "Отвязать",
    cmd_status: "Статус",
    cmd_help: "Справка",
  },
  en: {
    start_welcome:
      "👋 *Hi! I'm the FlowGroove bot.*\n\nI help you link Telegram to FlowGroove and send news from your bands.\n\nQuestions? Just write here.",
    consent_question:
      "🔔 *Notifications*\n\nSend notifications from your bands here: rehearsals, setlists, gigs?",
    btn_yes: "✅ Yes",
    btn_no: "❌ No",
    consent_done:
      "✅ *Done!*\n\nNotifications from your bands will arrive here.\n\nYou can import a photo in the app: Profile → Avatar → Use Telegram Photo.\n\nQuestions? Message support!",
    consent_need_link:
      "⚠️ *Link your account first*\n\nOpen the FlowGroove app → Profile → Link Telegram.",
    consent_cb_accepted: "✅ Accepted!",
    consent_cb_need_link: "⚠️ Link your account first",
    consent_error: "❌ Error. Please try again later.",
    consent_cb_error: "❌ Error",
    consent_denied_cb: "❌ Declined",
    consent_denied:
      "❌ *Got it*\n\nWe won't send you notifications.\n\nIf you change your mind - send /start",
    link_usage:
      "🔗 *How to link your account*\n\nOpen the FlowGroove app → Profile → Link Telegram.",
    link_already:
      "⚠️ *Already linked*\n\nTelegram is already linked to an account.\n\n/unlink to unlink.",
    link_not_found:
      "❌ *Not found*\n\nAccount `{userId}` not found.\n\nSign in to the FlowGroove app and tap Link Telegram again.",
    link_done: "✅ *Done!*\n\nTelegram linked to FlowGroove.",
    link_error:
      "❌ *Error*\n\nCouldn't link. Open the FlowGroove app → Profile → Link Telegram and try again.",
    unlink_not_linked: "❌ Telegram is not linked to FlowGroove.",
    unlink_done: "✅ Telegram unlinked from FlowGroove.",
    help_text:
      "📖 *Commands:*\n\n/start - Start, turn notifications on or off\n/link - How to link your account\n/unlink - Unlink\n/status - Status\n/help - This help\n\nTo link your account: FlowGroove app → Profile → Link Telegram.\n\nQuestions? Message support!",
    status_not_linked:
      "❌ *Not linked*\n\nOpen the FlowGroove app → Profile → Link Telegram.",
    status_ok:
      "✅ *Status*\n\nID: `{id}`\nName: {name}\nEmail: {email}\nTelegram: linked",
    support_not_configured:
      "⚠️ Support is not configured. Message @flowgroove_support",
    support_sent: "✅ Sent to support. We'll reply soon!",
    support_error: "❌ Failed to send. Please try again later.",
    cmd_start: "Start",
    cmd_link: "Link account",
    cmd_unlink: "Unlink",
    cmd_status: "Status",
    cmd_help: "Help",
  },
};

function pickLang(ctx) {
  const code = ctx && ctx.from && ctx.from.language_code;
  return code && code.startsWith("en") ? "en" : "ru";
}

function t(lang, key, vars = {}) {
  const table = STRINGS[lang] || STRINGS[DEFAULT_LANG];
  let str = table[key] != null ? table[key] : STRINGS[DEFAULT_LANG][key];
  if (str == null) return key;
  for (const [k, v] of Object.entries(vars)) {
    str = str.split(`{${k}}`).join(String(v));
  }
  return str;
}

module.exports = { t, pickLang, STRINGS, DEFAULT_LANG };
