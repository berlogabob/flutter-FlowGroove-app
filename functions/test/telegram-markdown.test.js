const assert = require("node:assert/strict");
const { fakeDb, renderMarkdown, errorsLoggedBy } = require("./helpers/telegram");
const { Telegram } = require("telegraf");
const {
  escapeMarkdown,
  sendToUser,
  notifyUids,
} = require("../src/telegram/services/notifications");
const { liveText } = require("../src/telegram/live_notify");
const {
  notifyRehearsalCreated,
  notifyRehearsalConfirmed,
} = require("../src/rehearsals");

const TRICKY = "Rock_n * [roll `x";

describe("Telegram notifications with special characters", function () {
  this.timeout(10000);
  let restore;
  let store;
  const seen = [];
  const notify = async (_uids, text) => seen.push(renderMarkdown(text));

  beforeEach(() => {
    seen.length = 0;
    store = {
      bands: { b1: { memberUids: ["u1"] } },
      users: { u1: { telegramId: "1", telegramConsent: true } },
    };
    restore = fakeDb(store);
  });
  afterEach(() => restore());

  it("escapeMarkdown shows the value exactly as written", () => {
    for (const value of [TRICKY, "a\\_b", "plain", "back\\"]) {
      assert.equal(renderMarkdown(escapeMarkdown(value)), value);
    }
  });

  it("a new rehearsal shows its title as written", async () => {
    await notifyRehearsalCreated("b1", { title: TRICKY }, { notify });
    assert.ok(seen[0].includes(TRICKY), seen[0]);
  });

  it("a confirmed rehearsal shows its title and place as written", async () => {
    await notifyRehearsalConfirmed(
      "b1",
      { status: "collecting" },
      { status: "confirmed", title: TRICKY, location: "Room_5 *b" },
      { notify },
    );
    assert.ok(seen[0].includes(TRICKY), seen[0]);
    assert.ok(seen[0].includes("Room_5 *b"), seen[0]);
  });

  it("a live ping shows the host, setlist and band as written", () => {
    const text = renderMarkdown(
      liveText({ setlistName: TRICKY, bandName: "B_nd", hostName: "Al*x_", sessionId: "s" }),
    );
    assert.ok(text.includes("Al*x_ is live"), text);
    assert.ok(text.includes(`${TRICKY} · B_nd`), text);
  });

  describe("delivery", () => {
    const callApi = Telegram.prototype.callApi;
    let calls;
    let answer;
    beforeEach(() => {
      calls = [];
      Telegram.prototype.callApi = async (_method, payload) => {
        calls.push(payload);
        return answer(payload);
      };
    });
    afterEach(() => {
      Telegram.prototype.callApi = callApi;
    });
    const badRequest = (description) =>
      Object.assign(new Error(`400: ${description}`), {
        response: { error_code: 400, description },
      });

    it("a text Telegram cannot format arrives as plain text", async () => {
      answer = (p) => {
        if (p.parse_mode) throw badRequest("Bad Request: can't parse entities: x");
      };
      assert.equal(await notifyUids(["u1"], "Reminder: a_b"), 1);
      assert.equal(calls.length, 2);
      assert.equal(calls[1].parse_mode, undefined);
      assert.equal(calls[1].text, "Reminder: a_b");
    });

    it("any other failure is not sent twice", async () => {
      answer = () => {
        throw badRequest("Bad Request: chat not found");
      };
      await assert.rejects(() => sendToUser("1", "hi"), /chat not found/);
      assert.equal(calls.length, 1);
      const lines = await errorsLoggedBy(async () => {
        assert.equal(await notifyUids(["u1"], "hi"), 0);
      });
      assert.equal(lines.length, 1);
    });
  });
});
