/**
 * One tool call to the FlowGroove gateway. Apart from server.js so it can be
 * tested without starting a server.
 *
 * The time limit is under the 60 seconds after which AI clients give up by
 * themselves, so the user still gets this explanation.
 */
export async function callGateway({ url, key, tool, args, readOnly, timeoutMs = 50000 }) {
  try {
    const res = await fetch(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${key}`,
      },
      body: JSON.stringify({ tool, args: args || {} }),
      signal: AbortSignal.timeout(timeoutMs),
    });
    const body = await res.text();
    return { content: [{ type: "text", text: body }], isError: !res.ok };
  } catch (e) {
    const advice = readOnly
      ? ""
      : " The change may have been saved. Look before you try again, or it can be made twice.";
    return {
      content: [{ type: "text", text: `Gateway error: ${e.message}.${advice}` }],
      isError: true,
    };
  }
}
