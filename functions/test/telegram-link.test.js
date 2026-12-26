const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const {
  fakeDb,
  fakeBot,
  fakeCtx,
  renderMarkdown,
  errorsLoggedBy,
} = require("./helpers/telegram");
const { admin } = require("../src/telegram/config");
const { STRINGS } = require("../src/telegram/i18n");
const handlers = fakeBot(
  require("../src/telegram/handlers/start"),
  require("../src/telegram/handlers/link"),
);

const TOKEN = "t".repeat(43);
const hash = crypto.createHash("sha256").update(TOKEN).digest("hex");

const asksConsent = (message) =>
  !!(message.extra.reply_markup || {}).inline_keyboard;

describe("Telegram linking and the notifications question", function () {
  this.timeout(10000);
  let restore;
  let store;
  beforeEach(() => {
    store = {
      users: { u1: { displayName: "Ann" } },
      telegramLinkTokens: {
        [hash]: {
          uid: "u1",
          expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() + 60000),
        },
      },
    };
    restore = fakeDb(store);
  });
  afterEach(() => restore());
  const linked = (extra = {}) =>
    Object.assign(store.users.u1, { telegramId: "42", ...extra });

  it("links a person who has no username and no last name", async () => {
    const ctx = fakeCtx({ startPayload: `link_${TOKEN}` });
    await errorsLoggedBy(() => handlers["/start"](ctx));
    assert.equal(store.users.u1.telegramId, "42");
    assert.equal(store.users.u1.telegramFirstName, "Ann");
    assert.equal(store.users.u1.telegramUsername, null);
    assert.equal(store.users.u1.telegramLastName, null);
  });

  it("logs why linking failed", async () => {
    store.users.u1 = null;
    Object.defineProperty(store.users, "u1", {
      get() {
        throw new Error("database is away");
      },
      enumerable: false,
    });
    const ctx = fakeCtx({ message: { text: `/link ${TOKEN}` } });
    const lines = await errorsLoggedBy(() => handlers["/link"](ctx));
    assert.match(lines.join("\n"), /database is away/);
    assert.ok(!lines.join("\n").includes(TOKEN));
  });

  for (const [name, ctxOf] of [
    ["/start", () => fakeCtx({ startPayload: `link_${TOKEN}` })],
    ["/link", () => fakeCtx({ message: { text: `/link ${TOKEN}` } })],
  ]) {
    it(`asks about notifications after ${name} has linked the account`, async () => {
      store.users.u1.telegramConsent = true; // left from an earlier link
      const ctx = ctxOf();
      await errorsLoggedBy(() => handlers[name](ctx));
      assert.equal(ctx.sent.filter(asksConsent).length, 1);
      assert.ok(asksConsent(ctx.sent.at(-1)));
      assert.match(ctx.sent.at(-1).text, /notifications/i);
      assert.equal(store.users.u1.telegramConsent, false, "off until answered");
    });
  }

  it("does not ask when the link did not work", async () => {
    const ctx = fakeCtx({ startPayload: "link_expired" });
    await handlers["/start"](ctx);
    assert.equal(ctx.sent.filter(asksConsent).length, 0);
  });

  it("/start asks a linked person again, and keeps the answer until they change it", async () => {
    linked({ telegramConsent: true });
    const ctx = fakeCtx();
    await handlers["/start"](ctx);
    assert.ok(asksConsent(ctx.sent.at(-1)));
    assert.equal(store.users.u1.telegramConsent, true);
  });

  it("/start tells a person without a link where to link", async () => {
    const ctx = fakeCtx();
    await handlers["/start"](ctx);
    assert.equal(ctx.sent.filter(asksConsent).length, 0);
    assert.match(ctx.sent.at(-1).text, /Link Telegram/);
  });

  it("Yes turns notifications on, also for a name with special characters", async () => {
    linked();
    const ctx = fakeCtx({ from: { first_name: "A`n_n" } });
    await errorsLoggedBy(() => handlers.consent_allow(ctx));
    assert.equal(store.users.u1.telegramConsent, true);
    assert.equal(ctx.sent.length, 1);
    assert.match(ctx.sent[0].text, /Done/);
  });

  it("No stores false", async () => {
    linked({ telegramConsent: true, telegramConsentDate: "x" });
    const ctx = fakeCtx();
    await handlers.consent_deny(ctx);
    assert.equal(store.users.u1.telegramConsent, false);
    assert.ok(!("telegramConsentDate" in store.users.u1));
    assert.match(ctx.sent[0].text, /notifications/i);
  });

  it("No works for a person without a link", async () => {
    const ctx = fakeCtx();
    await handlers.consent_deny(ctx);
    assert.equal(ctx.sent.length, 1);
    assert.deepEqual(store.users.u1, { displayName: "Ann" });
  });

  it("No is not confirmed when it could not be saved", async () => {
    linked({ telegramConsent: true });
    restore();
    const back = fakeDb(new Proxy(store, {
      get() {
        throw new Error("database is away");
      },
    }));
    try {
      const ctx = fakeCtx();
      const lines = await errorsLoggedBy(() => handlers.consent_deny(ctx));
      assert.match(lines.join("\n"), /database is away/);
      assert.match(ctx.sent[0].text, /Error/);
    } finally {
      back();
    }
  });

  it("/unlink clears the answer too", async () => {
    linked({ telegramConsent: true, telegramConsentDate: "x" });
    await handlers["/unlink"](fakeCtx());
    assert.deepEqual(store.users.u1, { displayName: "Ann" });
  });

  it("no text sends people to look for a user id", () => {
    for (const [lang, table] of Object.entries(STRINGS)) {
      for (const [key, text] of Object.entries(table)) {
        assert.ok(!/your_user_id|<id>|ваш ID|your ID/i.test(text), `${lang}.${key}`);
      }
      for (const key of ["link_usage", "consent_need_link", "help_text", "status_not_linked"]) {
        assert.match(table[key], /Link Telegram/, `${lang}.${key}`);
      }
    }
  });

  it("every fixed text is valid Markdown", () => {
    for (const table of Object.values(STRINGS)) {
      for (const [key, text] of Object.entries(table)) {
        if (key !== "support_not_configured") renderMarkdown(text); // sent as plain text
      }
    }
  });
});
