/**
 * Test doubles for the Telegram bot: no emulator, no network.
 */
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "repsync-app-callable-test";
process.env.FIREBASE_CONFIG =
  process.env.FIREBASE_CONFIG ||
  JSON.stringify({ projectId: "repsync-app-callable-test" });
process.env.TELEGRAM_BOT_TOKEN = process.env.TELEGRAM_BOT_TOKEN || "1:test";
process.env.SUPPORT_GROUP_ID = "-100";
process.env.ADMIN_IDS = "7";

const { db, admin } = require("../../src/telegram/config");

/**
 * What Telegram does with a legacy Markdown text: returns the text people see,
 * or throws the error the Bot API answers with. A backslash escapes only
 * outside an entity.
 */
function renderMarkdown(text) {
  let out = "";
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (c === "\\" && "_*`[".includes(text[i + 1] || " ")) {
      out += text[i + 1];
      i += 2;
      continue;
    }
    if (!"_*`[".includes(c)) {
      out += c;
      i++;
      continue;
    }
    const end = text.indexOf(c === "[" ? "]" : c, i + 1);
    if (end < 0) {
      throw new Error(
        `400: Bad Request: can't parse entities: Can't find end of the entity starting at byte offset ${i}`,
      );
    }
    out += text.slice(i + 1, end);
    i = end + 1;
    if (c === "[" && text[i] === "(") i = text.indexOf(")", i) + 1;
  }
  return out;
}

/** What the reader sees; throws when Telegram would refuse the message. */
function deliver(text, extra) {
  return extra && extra.parse_mode === "Markdown" ? renderMarkdown(text) : text;
}

const isDelete = (v) =>
  v instanceof admin.firestore.FieldValue &&
  v.isEqual(admin.firestore.FieldValue.delete());

/**
 * Replaces the handful of Firestore calls the bot makes with an in-memory
 * store `{ collection: { id: data } }`. Like the real one, a write with an
 * undefined value throws. Returns a function that puts the original back.
 */
function fakeDb(store) {
  const write = (col, id, data) => {
    for (const [k, v] of Object.entries(data)) {
      if (v === undefined) {
        throw new Error(`Cannot use "undefined" as a Firestore value (found in field "${k}").`);
      }
      if (isDelete(v)) delete store[col][id][k];
      else store[col][id][k] = v;
    }
  };
  const ref = (col, id) => ({
    col,
    id,
    get: async () => snap(col, id),
    update: async (data) => write(col, id, data),
    set: async (data) => {
      (store[col] = store[col] || {})[id] = {};
      write(col, id, data);
    },
  });
  const snap = (col, id) => {
    const data = (store[col] || {})[id];
    return { id, ref: ref(col, id), exists: !!data, data: () => data && { ...data } };
  };
  const original = {
    collection: Object.getOwnPropertyDescriptor(db, "collection"),
    runTransaction: Object.getOwnPropertyDescriptor(db, "runTransaction"),
  };
  db.collection = (col) => ({
    doc: (id) => ref(col, id),
    where: (field, _op, value) => ({
      limit: () => ({
        get: async () => {
          const docs = Object.keys(store[col] || {})
            .filter((id) => store[col][id][field] === value)
            .slice(0, 1)
            .map((id) => snap(col, id));
          return { empty: docs.length === 0, docs };
        },
      }),
    }),
  });
  db.runTransaction = async (fn) =>
    fn({ get: (r) => r.get(), delete: (r) => delete store[r.col][r.id] });
  return () => {
    for (const [name, own] of Object.entries(original)) {
      if (own) Object.defineProperty(db, name, own);
      else delete db[name];
    }
  };
}

/** Registers the real handlers on a recorder instead of a Telegraf bot. */
function fakeBot(...modules) {
  const handlers = {};
  const bot = {
    start: (fn) => (handlers["/start"] = fn),
    help: (fn) => (handlers["/help"] = fn),
    command: (name, fn) => (handlers[`/${name}`] = fn),
    action: (name, fn) => (handlers[name] = fn),
    on: (name, fn) => (handlers[name] = fn),
  };
  for (const m of modules) m.register(bot);
  return handlers;
}

/** A Telegram context whose `sent` holds what each chat really receives. */
function fakeCtx({ from, chat, message, startPayload } = {}) {
  const sent = [];
  const sender = { id: 42, first_name: "Ann", language_code: "en", ...from };
  const here = chat || { id: sender.id, type: "private" };
  const send = async (chatId, text, extra = {}) =>
    sent.push({ chatId: String(chatId), text: deliver(text, extra), extra });
  return {
    sent,
    from: sender,
    chat: here,
    message,
    startPayload,
    reply: (text, extra) => send(here.id, text, extra),
    answerCbQuery: async () => {},
    telegram: { sendMessage: send },
  };
}

/** Collects console.error lines while [fn] runs. */
async function errorsLoggedBy(fn) {
  const original = console.error;
  const lines = [];
  console.error = (...args) => lines.push(args.map(String).join(" "));
  try {
    await fn();
  } finally {
    console.error = original;
  }
  return lines;
}

module.exports = { fakeDb, fakeBot, fakeCtx, renderMarkdown, errorsLoggedBy };
