const assert = require("node:assert/strict");
const { fakeDb, fakeBot, fakeCtx, errorsLoggedBy } = require("./helpers/telegram");
const handlers = fakeBot(
  require("../src/telegram/handlers/status"),
  require("../src/telegram/handlers/admin"),
  require("../src/telegram/handlers/support"),
);

const TRICKY = "see my_file*.pdf [x";
const GROUP = { id: -100, type: "supergroup", title: "Help_desk" };

describe("Telegram support and status", function () {
  this.timeout(10000);
  let restore;
  let store;
  beforeEach(() => {
    store = {
      users: { u1: { telegramId: "42", displayName: "A_n", email: "a_b@example.com" } },
      support_topics: { 42: { threadId: 9 } },
    };
    restore = fakeDb(store);
  });
  afterEach(() => restore());

  it("a message to support arrives as written", async () => {
    const ctx = fakeCtx({ from: { username: "an_n" }, message: { text: TRICKY } });
    await handlers.text(ctx);
    assert.equal(ctx.sent[0].chatId, "-100");
    assert.equal(ctx.sent[0].extra.message_thread_id, 9);
    assert.ok(ctx.sent[0].text.includes("an_n") && ctx.sent[0].text.includes(TRICKY));
    assert.match(ctx.sent[1].text, /Sent to support/);
  });

  it("a message to a group without topics arrives as written", async () => {
    store.support_topics = {};
    const ctx = fakeCtx({ message: { text: TRICKY } });
    ctx.telegram.createForumTopic = async () => {
      throw new Error("not a forum");
    };
    await errorsLoggedBy(() => handlers.text(ctx));
    assert.ok(ctx.sent[0].text.includes(TRICKY));
    assert.match(ctx.sent[1].text, /Sent to support/);
  });

  it("a failed message to support is logged", async () => {
    const ctx = fakeCtx({ message: { text: "hi" } });
    ctx.telegram.sendMessage = async () => {
      throw new Error("group is gone");
    };
    const lines = await errorsLoggedBy(() => handlers.text(ctx));
    assert.match(lines.join("\n"), /group is gone/);
    assert.match(ctx.sent[0].text, /Failed to send/);
  });

  it("a support reply arrives as written", async () => {
    const ctx = fakeCtx({ chat: GROUP, message: { text: TRICKY, message_thread_id: 9 } });
    await errorsLoggedBy(() => handlers.text(ctx));
    assert.equal(ctx.sent.length, 1);
    assert.equal(ctx.sent[0].chatId, "42");
    assert.ok(ctx.sent[0].text.includes(TRICKY));
  });

  it("the agent is told when a support reply does not arrive", async () => {
    const ctx = fakeCtx({ chat: GROUP, message: { text: "hi", message_thread_id: 9 } });
    ctx.telegram.sendMessage = async () => {
      throw new Error("Forbidden: bot was blocked_by the user");
    };
    const lines = await errorsLoggedBy(() => handlers.text(ctx));
    assert.equal(lines.length, 1);
    assert.equal(ctx.sent.length, 1);
    assert.equal(ctx.sent[0].chatId, "-100");
    assert.equal(ctx.sent[0].extra.message_thread_id, 9);
    assert.match(ctx.sent[0].text, /blocked_by the user/);
  });

  it("/reply arrives as written and reports a failure", async () => {
    const from = { id: 7 };
    const ctx = fakeCtx({ from, chat: GROUP, message: { text: `/reply 42 ${TRICKY}` } });
    await handlers["/reply"](ctx);
    assert.equal(ctx.sent[0].chatId, "42");
    assert.ok(ctx.sent[0].text.includes(TRICKY));

    const failing = fakeCtx({ from, chat: GROUP, message: { text: "/reply 42 hi" } });
    failing.telegram.sendMessage = async () => {
      throw new Error("can't find_it");
    };
    await handlers["/reply"](failing);
    assert.match(failing.sent[0].text, /can't find_it/);
  });

  it("/get_id works in a chat with any title", async () => {
    const ctx = fakeCtx({ from: { id: 7 }, chat: GROUP, message: { text: "/get_id" } });
    await handlers["/get_id"](ctx);
    assert.ok(ctx.sent[0].text.includes("Help_desk"));
  });

  it("/status shows the name and e-mail as written", async () => {
    const ctx = fakeCtx({ message: { text: "/status" } });
    await handlers["/status"](ctx);
    assert.ok(ctx.sent[0].text.includes("Name: A_n"), ctx.sent[0].text);
    assert.ok(ctx.sent[0].text.includes("a_b@example.com"), ctx.sent[0].text);
  });
});
