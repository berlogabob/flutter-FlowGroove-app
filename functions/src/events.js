/**
 * Event participants: attaching a person to ONE event without putting them in
 * the band.
 *
 * A guest pianist, a venue's art director, a sound engineer and a wedding
 * couple all need part of an event and nothing else. Band membership is far too
 * blunt for that — it hands over the whole song pool, every other setlist, and
 * a permanent role describing one night's work.
 *
 * Two rules shape everything here:
 *
 *  1. SCOPING HAPPENS ON THE SERVER. `getEventView` builds the payload from the
 *     caller's grant and never sends an area they cannot see. Filtering in the
 *     app would leave the data on the wire, which is exactly the leak we are
 *     trying to close — a wedding couple must not receive chord charts at all,
 *     not merely have them hidden.
 *
 *  2. SUGGESTING NEEDS NO ACCOUNT, EDITING DOES. A client or a venue will never
 *     complete a signup, so they propose changes from a plain link. Anyone who
 *     actually changes stored data signs in first, so every write carries a uid
 *     and the security rules can gate on it.
 *
 * Grants are owned by this module and live in their own documents, never as
 * fields on the setlist — see writeGrants() for why that distinction is the
 * whole design.
 */

const crypto = require("node:crypto");
const functions = require("firebase-functions");
const functionsV1 = require("firebase-functions/v1");
const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();

const AREAS = ["eventInfo", "runningOrder", "songDetail", "stage", "rider"];
const SUGGESTION_TYPES = ["reorder", "add", "remove", "note"];

function proposalFingerprint(items) {
  if (!Array.isArray(items) || items.length === 0) return null;
  const ids = new Set();
  const tuples = [];
  for (const item of items) {
    if (!item || typeof item !== "object" || Array.isArray(item) ||
        typeof item.id !== "string" || !item.id || item.id.includes("/") || ids.has(item.id)) return null;
    ids.add(item.id);
    const type = item.type || (item.songId ? "song" : "");
    if (typeof type !== "string" || (item.type != null && !["song", "break"].includes(item.type)) ||
      (type === "song" && (typeof item.songId !== "string" || !item.songId || item.songId.includes("/"))) ||
      (type !== "song" && type !== "break") ||
      (type === "break" && item.songId != null) ||
      (item.tuningPresetId != null && (typeof item.tuningPresetId !== "string" || item.tuningPresetId.includes("/"))) ||
      (item.breakType != null && typeof item.breakType !== "string") ||
      (item.breakLabel != null && typeof item.breakLabel !== "string") ||
      (item.performerIds != null && (!Array.isArray(item.performerIds) || item.performerIds.some((id) => typeof id !== "string" || !id || id.includes("/"))))) {
      return null;
    }
    tuples.push([item.id, type, type === "song" ? item.songId : "", item.tuningPresetId ?? null,
      item.breakType ?? null, item.breakLabel ?? null, item.performerIds ?? []]);
  }
  return crypto.createHash("sha256").update(JSON.stringify(tuples), "utf8").digest("hex");
}

function validProposal(proposal, kind) {
  if (!proposal || typeof proposal !== "object" || Array.isArray(proposal) ||
      proposal.version !== 1 || proposal.kind !== kind ||
      typeof proposal.baseFingerprint !== "string" || !/^[a-f0-9]{64}$/.test(proposal.baseFingerprint)) return false;
  const fields = { add: ["version", "kind", "baseFingerprint", "songId", "beforeItemId"],
    remove: ["version", "kind", "baseFingerprint", "itemId"],
    reorder: ["version", "kind", "baseFingerprint", "itemIds"] }[kind];
  if (!fields || Object.keys(proposal).some((key) => !fields.includes(key))) return false;
  const id = (value) => typeof value === "string" && value.length > 0 && !value.includes("/");
  if (kind === "add") return id(proposal.songId) && (proposal.beforeItemId === undefined || id(proposal.beforeItemId));
  if (kind === "remove") return id(proposal.itemId);
  return Array.isArray(proposal.itemIds) && proposal.itemIds.every(id) && new Set(proposal.itemIds).size === proposal.itemIds.length;
}

// A capability URL should not be valid forever — anyone who ever saw the link
// keeps the access it carries, and links leak through screenshots, chat logs
// and browser history. W3C "Good Practices for Capability URLs" §2.4.
const SHARE_TTL_DAYS = 90;

// One anonymous link holder can otherwise fill a band's suggestions
// subcollection. Per token, not per band: revoking the noisy link is then the
// whole remedy and nobody else is affected.
const MAX_SUGGESTIONS_PER_TOKEN = 25;

// getEventView fans out over the event's songs. Firestore's getAll takes them
// in one round trip, but an unbounded list is still an unbounded response.
const MAX_EVENT_SONGS = 100;

function cleanString(value) {
  return typeof value === "string" ? value.trim() : "";
}

function requireAuth(request) {
  if (!request.auth) {
    throw new functions.https.HttpsError(
      "unauthenticated",
      "Request must be authenticated.",
    );
  }
  return request.auth.uid;
}

/**
 * The shared demo account is read-only and must never gain access to real
 * data. Mirrors isDemoUser in bands.js / account.js — the token claim first so
 * the common case costs no read.
 */
async function isDemoUser(uid, token = {}) {
  if (token && token.demo === true) return true;
  const doc = await db.collection("users").doc(uid).get();
  return doc.exists && doc.data().accessRole === "demo";
}

async function refuseDemo(request, what) {
  const uid = request.auth && request.auth.uid;
  if (!uid) return;
  if (await isDemoUser(uid, (request.auth && request.auth.token) || {})) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      `The demo account cannot ${what}.`,
    );
  }
}

// ---------------------------------------------------------------------------
// Grants
// ---------------------------------------------------------------------------

/** Drop anything that is not a known area/level, so a malformed roster entry
 *  can never widen a grant. Mirrors sanitizeAccess in lib/models/event_access.dart. */
function sanitizeAccess(access) {
  const out = {};
  if (!access || typeof access !== "object") return out;
  for (const [area, level] of Object.entries(access)) {
    if (AREAS.includes(area) && (level === "view" || level === "edit")) {
      out[area] = level;
    }
  }
  return out;
}

/**
 * Everyone on `people` who is linked to an account AND actually granted
 * something. A roster entry that is only a name on a stage plot grants nothing.
 */
function grantedParticipants(people) {
  return (people || [])
    .filter((p) => p && cleanString(p.uid))
    .map((p) => ({ ...p, uid: cleanString(p.uid), access: sanitizeAccess(p.access) }))
    .filter((p) => Object.keys(p.access).length > 0);
}

function parseScope(data = {}) {
  const bandId = cleanString((data || {}).bandId);
  const ownerUid = cleanString((data || {}).ownerUid);
  if (!!bandId === !!ownerUid) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "Exactly one of bandId or ownerUid is required.",
    );
  }
  return bandId ? { bandId } : { ownerUid };
}

function scopeRef(scope) {
  return scope.bandId
    ? db.collection("bands").doc(scope.bandId)
    : db.collection("users").doc(scope.ownerUid);
}

function setlistRef(scope, setlistId) {
  return scopeRef(scope).collection("setlists").doc(setlistId);
}

function grantRef(scope, setlistId, uid) {
  return setlistRef(scope, setlistId).collection("grants").doc(uid);
}

/** Returns the band, or null for a personal event. */
async function requireScopeWriter(scope, uid) {
  if (scope.bandId) {
    const band = await loadBand(scope.bandId);
    requireBandWriter(band, uid);
    return band;
  }
  if (uid !== scope.ownerUid) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "Only the owner can manage personal event sharing.",
    );
  }
  return null;
}

/** The owner of a personal event, or anybody in the band: never a guest. */
function belongsToScope(scope, band, uid) {
  if (!uid) return false;
  return scope.ownerUid === uid || (!!band && [...(band.memberUids || []),
    ...(band.adminUids || []), ...(band.editorUids || [])].includes(uid));
}

const fullAccess = () => Object.fromEntries(AREAS.map((a) => [a, "edit"]));

function inviteRef(uid, setlistId) {
  return db.collection("users").doc(uid).collection("eventInvites").doc(setlistId);
}

/**
 * Write the grants for an event, in two places, in one batch.
 *
 * WHY NOT FIELDS ON THE SETLIST: Firestore has no partial writes — a rule either
 * accepts a document write or rejects all of it — so anything stored on a
 * document the client rewrites is only as durable as the oldest client build in
 * the wild. It bit us for real: on 2026-08-21 an app build that predated these
 * fields did an ordinary `.set(setlist.toJson())` while adding a break divider
 * and silently deleted every grant on the setlist. Merge fixes new clients and
 * cannot fix installed ones.
 *
 * Firebase's own guidance is to put such data in a separate document
 * ("Control access to specific fields"), and to keep roles in their own
 * collection rather than on the target document once sharing gets complex
 * ("Secure data access for users and groups"). So:
 *
 *   bands/{b}/setlists/{s}/grants/{uid}   <- what the rules read (client: no write)
 *   users/{uid}/eventInvites/{setlistId}  <- how a guest FINDS the event
 *
 * The second exists because Firebase's RBAC guidance never solves "resources
 * shared with me", and querying it any other way would drag the grant back onto
 * the setlist document. It also lets the rules drop a collection-group rule over
 * `{path=**}/setlists`, which matched every user's personal setlists too.
 */
async function writeGrants(scope, setlistId, people, setlist = {}) {
  const granted = grantedParticipants(people);
  const wanted = new Map(granted.map((p) => [p.uid, p]));

  const existing = await setlistRef(scope, setlistId).collection("grants").get();
  const batch = db.batch();
  const now = new Date().toISOString();

  // Revoke first: anyone dropped from the roster loses both records.
  for (const doc of existing.docs) {
    if (!wanted.has(doc.id)) {
      batch.delete(doc.ref);
      batch.delete(inviteRef(doc.id, setlistId));
    }
  }

  for (const person of granted) {
    batch.set(grantRef(scope, setlistId, person.uid), {
      uid: person.uid,
      participantId: person.id || "",
      access: person.access,
      canSuggest: person.canSuggest === true,
      grantedAt: now,
    });
    // Enough for the guest's "Guest appearances" list without reading a band
    // collection they have no access to.
    batch.set(inviteRef(person.uid, setlistId), {
      ...scope,
      setlistId,
      name: setlist.name || "",
      eventDateTime: setlist.eventDateTime || null,
      eventLocation: setlist.eventLocation || null,
      role: person.role || "",
      updatedAt: now,
    });
  }

  await batch.commit();
  return granted;
}

/** The caller's grant for this event, or null. */
async function loadGrant(scope, setlistId, uid) {
  if (!uid) return null;
  const doc = await grantRef(scope, setlistId, uid).get();
  if (!doc.exists) return null;
  const g = doc.data();
  return { ...g, access: sanitizeAccess(g.access) };
}

async function loadBand(bandId) {
  const doc = await db.collection("bands").doc(bandId).get();
  if (!doc.exists) {
    throw new functions.https.HttpsError("not-found", "Band not found.");
  }
  return doc.data();
}

async function loadSetlist(scope, setlistId) {
  const doc = await setlistRef(scope, setlistId).get();
  if (!doc.exists) {
    throw new functions.https.HttpsError("not-found", "Event not found.");
  }
  return doc.data();
}

function requireBandWriter(band, uid) {
  const isAdmin = (band.adminUids || []).includes(uid);
  const isEditor = (band.editorUids || []).includes(uid);
  if (!isAdmin && !isEditor) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "Only band admins and editors can manage event sharing.",
    );
  }
}

// ---------------------------------------------------------------------------
// Share tokens
// ---------------------------------------------------------------------------
//
// The link is `<tokenId>.<secret>`. Only the secret's hash is stored, so a dump
// of the eventShares collection does not yield working links. The tokenId keeps
// band/setlist ids out of the URL and makes revocation a single delete.

const hash = (secret) =>
  crypto.createHash("sha256").update(secret).digest("hex");

function parseToken(token) {
  const [tokenId, secret] = cleanString(token).split(".");
  if (!tokenId || !secret) {
    throw new functions.https.HttpsError("invalid-argument", "Invalid link.");
  }
  return { tokenId, secret };
}

/** Setlist ids are only unique within their band or owner. */
function shareInScope(share, scope) {
  return scope.bandId ?
    share.bandId === scope.bandId :
    !share.bandId && share.ownerUid === scope.ownerUid;
}

const claimKey = (participantId, uid) => JSON.stringify([participantId, uid]);

/**
 * Claims the band has revoked on this event: claimKey -> the share refs that
 * say so (`revokedUid`).
 *
 * Clearing the uid on the roster is not enough. The roster is rewritten whole
 * by clients, so an editor that was open during the revoke saves the old uid
 * back, and grants follow the roster. The share document is server-only.
 */
async function revokedClaims(scope, setlistId, tx) {
  // Single-field query (auto-indexed); the scope is checked in memory.
  const query = db.collection("eventShares").where("setlistId", "==", setlistId);
  const snap = await (tx ? tx.get(query) : query.get());
  const out = new Map();
  for (const doc of snap.docs) {
    const share = doc.data();
    if (!share.revokedUid || !shareInScope(share, scope)) continue;
    const key = claimKey(share.participantId, share.revokedUid);
    out.set(key, [...(out.get(key) || []), doc.ref]);
  }
  return out;
}

/** The person without their account link: a name on the roster, no access. */
function unlinked(person) {
  const { uid: _uid, ...rest } = person;
  return rest;
}

/** `people` with every revoked claim unlinked. */
function withoutRevoked(people, revoked) {
  return people.map((p) =>
    p && revoked.has(claimKey(p.id, cleanString(p.uid))) ? unlinked(p) : p);
}

/** Resolve a raw token to its share, or throw. Never leaks why it failed. */
async function resolveToken(token, tx) {
  const { tokenId, secret } = parseToken(token);
  const ref = db.collection("eventShares").doc(tokenId);
  const doc = await (tx ? tx.get(ref) : ref.get());
  const share = doc.exists ? doc.data() : null;
  const expected = share && share.secretHash ? share.secretHash : "";
  const actual = hash(secret);
  // Absent expiresAt means a link minted before expiry existed: those keep
  // working rather than dying silently on deploy day. New ones always carry it.
  const expired =
    !!share && !!share.expiresAt && Date.parse(share.expiresAt) <= Date.now();
  const ok =
    share &&
    !share.revoked &&
    !expired &&
    expected.length === actual.length &&
    crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(actual));
  if (!ok) {
    // One message for missing, revoked, expired and wrong-secret alike: a
    // link that distinguishes them is an oracle for guessing valid tokenIds.
    throw new functions.https.HttpsError(
      "permission-denied",
      "This link is no longer valid.",
    );
  }
  return { tokenId, ...share };
}

/**
 * Create a share link for one person already on the event roster.
 * Input:  { bandId OR ownerUid, setlistId, participantId }
 * Output: { token, tokenId } — the raw token is returned ONCE and never stored.
 */
exports.createEventShare = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const scope = parseScope(request.data);
  const { setlistId, participantId } = request.data || {};
  if (!setlistId || !participantId) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "setlistId and participantId are required.",
    );
  }

  await refuseDemo(request, "share events");
  await requireScopeWriter(scope, uid);
  const setlist = await loadSetlist(scope, setlistId);
  const people = (setlist.eventKit && setlist.eventKit.people) || [];
  const person = people.find((p) => p && p.id === participantId);
  if (!person) {
    throw new functions.https.HttpsError(
      "not-found",
      "That person is not on this event's roster.",
    );
  }

  const tokenId = crypto.randomUUID();
  const secret = crypto.randomBytes(24).toString("base64url");
  const now = Date.now();
  const expiresAt = new Date(
    now + SHARE_TTL_DAYS * 24 * 60 * 60 * 1000,
  ).toISOString();
  await db.collection("eventShares").doc(tokenId).set({
    tokenId,
    ...scope,
    setlistId,
    participantId,
    secretHash: hash(secret),
    revoked: false,
    expiresAt,
    suggestionCount: 0,
    createdBy: uid,
    createdAt: new Date(now).toISOString(),
  });

  // expiresAt is returned so the band can be told when the link dies. The
  // secret is not stored and is never returned again.
  return { tokenId, token: `${tokenId}.${secret}`, expiresAt };
});

/**
 * Revoke one person's link without touching anyone else's. If somebody already
 * claimed the place it opens, their access to the event ends with it.
 */
exports.revokeEventShare = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const tokenId = cleanString((request.data || {}).tokenId);
  if (!tokenId) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "tokenId is required.",
    );
  }
  await refuseDemo(request, "revoke event links");
  const ref = db.collection("eventShares").doc(tokenId);
  await db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    if (!doc.exists) return;
    const share = doc.data();
    const scope = parseScope(share);
    await requireScopeWriter(scope, uid);
    // Already done. Its place may have been claimed again through a newer link.
    if (share.revoked) return;
    const eventRef = setlistRef(scope, share.setlistId);
    const event = await tx.get(eventRef);
    const kit = (event.exists && event.data().eventKit) || {};
    const people = Array.isArray(kit.people) ? kit.people : [];
    const person = people.find((p) => p && p.id === share.participantId);
    const claimedBy = person ? cleanString(person.uid) : "";
    const now = new Date().toISOString();
    tx.update(ref, {
      revoked: true,
      revokedAt: now,
      ...(claimedBy ? { revokedUid: claimedBy } : {}),
    });
    if (!claimedBy) return;
    const next = people.map((p) => (p === person ? unlinked(p) : p));
    tx.update(eventRef, { "eventKit.people": next, updatedAt: now });
    // The setlist trigger rewrites the grants too, but revoked must mean now.
    // Someone who also holds another place on this event keeps that one: the
    // trigger narrows their grant to it.
    if (!next.some((p) => p && cleanString(p.uid) === claimedBy)) {
      tx.delete(grantRef(scope, share.setlistId, claimedBy));
      tx.delete(inviteRef(claimedBy, share.setlistId));
    }
  });
  return { revoked: true };
});

/**
 * A host app sends a heartbeat every minute while it hosts. One that has not
 * been heard from for this long has crashed, lost its network or been killed,
 * and its session is not offered as live any more. Sessions from app versions
 * without a heartbeat keep the old rule (status only).
 */
const LIVE_STALE_MS = 3 * 60 * 1000;

function isSessionLive(session, nowMs = Date.now()) {
  if (session.status !== "live") return false;
  const beat = session.heartbeatAt;
  if (!beat || typeof beat.toMillis !== "function") return true;
  return nowMs - beat.toMillis() <= LIVE_STALE_MS;
}
// Exported for tests.
exports.isSessionLive = isSessionLive;

exports.setEventLive = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const scope = parseScope(request.data);
  const { setlistId, sessionId, endedSessionId } = request.data || {};
  const validId = (value) => typeof value === "string" && value.length > 0 && value.length <= 128 && !/[\\/]/.test(value);
  if (!validId(scope.bandId || scope.ownerUid) || !validId(setlistId) || (sessionId !== null && !validId(sessionId)) ||
      (endedSessionId !== undefined && !validId(endedSessionId))) {
    throw new functions.https.HttpsError("invalid-argument", "Valid scope, setlistId and sessionId are required.");
  }
  await refuseDemo(request, "go live");
  await requireScopeWriter(scope, uid);
  const parent = setlistRef(scope, setlistId);
  const publication = parent.collection("eventPublication").doc("live");
  await db.runTransaction(async (tx) => {
    const event = await tx.get(parent);
    if (!event.exists) throw new functions.https.HttpsError("not-found", "Event not found.");
    if (sessionId === null) {
      // Ending one session must not unlink another host's newer one: clear
      // only a link to the session that ended. Older apps send no
      // endedSessionId; for them, only the host who set the link clears it.
      const current = await tx.get(publication);
      if (!current.exists) return;
      const link = current.data();
      const mine = endedSessionId !== undefined ?
        link.sessionId === endedSessionId :
        !link.hostUid || link.hostUid === uid;
      if (mine) tx.delete(publication);
      return;
    }
    const session = await tx.get(db.collection("liveSessions").doc(sessionId));
    if (!session.exists || session.data().hostUid !== uid) {
      throw new functions.https.HttpsError("permission-denied", "Only the session host can link it.");
    }
    // bandId lets getMyLiveSessions find a band's live events with one
    // collection-group query; personal events keep no such field.
    tx.set(publication, {
      sessionId, hostUid: uid, setlistId, ...(scope.bandId ? { bandId: scope.bandId } : {}),
      updatedAt: new Date().toISOString(),
    });
  });
  return { sessionId };
});

/**
 * The band sessions the caller can join live right now: every band they are in
 * whose setlist has a linked session that is still live, plus sessions a band
 * member started on one of the band's songs. Feeds the app's
 * "Live now" card, so a band member finds the session without the link.
 * Ordered newest first; empty when nothing is live.
 */
exports.getMyLiveSessions = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const bands = await db.collection("bands").where("memberUids", "array-contains", uid).get();
  if (bands.empty) return { sessions: [] };
  const bandById = new Map(bands.docs.map((b) => [b.id, b.data()]));
  const ids = [...bandById.keys()];
  const links = [];
  // "in" takes at most 30 values.
  for (let i = 0; i < ids.length; i += 30) {
    const snap = await db.collectionGroup("eventPublication")
      .where("bandId", "in", ids.slice(i, i + 30)).get();
    links.push(...snap.docs.filter((d) => d.id === "live").map((d) => d.data()));
  }
  const sessions = [];
  for (const link of links) {
    if (!link.sessionId || !link.setlistId) continue;
    const [session, setlist] = await Promise.all([
      db.collection("liveSessions").doc(link.sessionId).get(),
      setlistRef({ bandId: link.bandId }, link.setlistId).get(),
    ]);
    if (!session.exists || !setlist.exists || !isSessionLive(session.data())) continue;
    const band = bandById.get(link.bandId) || {};
    const host = (band.members || []).find((m) => m && m.uid === session.data().hostUid);
    sessions.push({
      sessionId: link.sessionId,
      bandId: link.bandId,
      bandName: band.name || "",
      setlistId: link.setlistId,
      setlistName: setlist.data().name || "",
      hostUid: session.data().hostUid,
      hostName: (host && host.displayName) || "",
      isHost: session.data().hostUid === uid,
      updatedAt: link.updatedAt || "",
    });
  }
  // Sessions started on one band song, with no event behind them: the host
  // app writes the song's bandId on the session. That field is the host's own
  // word, so it counts only when the host is in that band.
  const listed = new Set(sessions.map((s) => s.sessionId));
  for (let i = 0; i < ids.length; i += 30) {
    const snap = await db.collection("liveSessions").where("bandId", "in", ids.slice(i, i + 30)).get();
    for (const doc of snap.docs) {
      const data = doc.data();
      if (listed.has(doc.id) || !isSessionLive(data)) continue;
      const band = bandById.get(data.bandId) || {};
      if (!(band.memberUids || []).includes(data.hostUid)) continue;
      const host = (band.members || []).find((m) => m && m.uid === data.hostUid);
      const created = data.createdAt && typeof data.createdAt.toDate === "function" ?
        data.createdAt.toDate().toISOString() : "";
      listed.add(doc.id);
      sessions.push({
        sessionId: doc.id,
        bandId: data.bandId,
        bandName: band.name || "",
        setlistId: "",
        setlistName: (data.song && data.song.title) || "",
        hostUid: data.hostUid,
        hostName: (host && host.displayName) || data.hostName || "",
        isHost: data.hostUid === uid,
        updatedAt: created,
      });
    }
  }
  sessions.sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  return { sessions };
});

exports.setEventSuggestionCandidate = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const scope = parseScope(request.data);
  const { setlistId, songId, published } = request.data || {};
  const validId = (value) => typeof value === "string" && value.length > 0 && value.length <= 128 && !/[\\/]/.test(value);
  if (!validId(scope.bandId || scope.ownerUid) || !validId(setlistId) || !validId(songId) || typeof published !== "boolean") {
    throw new functions.https.HttpsError("invalid-argument", "Valid scope, setlistId, songId and boolean published are required.");
  }
  await refuseDemo(request, "publish suggestion candidates");
  await requireScopeWriter(scope, uid);
  const parent = setlistRef(scope, setlistId);
  const publication = parent.collection("eventPublication").doc("candidates");
  await db.runTransaction(async (tx) => {
    const event = await tx.get(parent);
    if (!event.exists) throw new functions.https.HttpsError("not-found", "Event not found.");
    const snap = await tx.get(publication);
    const candidates = snap.exists ? snap.data().candidates || [] : [];
    const present = candidates.some((entry) => entry.id === songId);
    if (present === published) return;
    if (!published) {
      tx.set(publication, { candidates: candidates.filter((entry) => entry.id !== songId) });
      return;
    }
    const song = await tx.get(scopeRef(scope).collection("songs").doc(songId));
    if (!song.exists) throw new functions.https.HttpsError("not-found", "Song not found.");
    if (candidates.length >= 50) {
      throw new functions.https.HttpsError("failed-precondition", "An event can publish at most 50 suggestion candidates.");
    }
    const metadata = song.data().materialized || song.data();
    tx.set(publication, { candidates: [...candidates, {
      id: songId, title: metadata.title || "", artist: metadata.artist || "",
    }] });
  });
  return { published };
});

/** uid -> name for the people who made links, in the band or not any more. */
async function creatorNames(band, uids) {
  const names = new Map(((band && band.members) || [])
    .filter((m) => m && m.uid && m.displayName)
    .map((m) => [m.uid, m.displayName]));
  const unknown = [...new Set(uids)].filter((uid) => uid && !names.has(uid));
  const users = unknown.length ?
    await db.getAll(...unknown.map((uid) => db.collection("users").doc(uid))) : [];
  for (const user of users) {
    if (user.exists) names.set(user.id, user.data().displayName || "");
  }
  return names;
}

exports.listEventShares = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const scope = parseScope(request.data);
  const { setlistId, cursor } = request.data || {};
  const validId = (value) => typeof value === "string" && value.length > 0 && value.length <= 128 && !/[\\/]/.test(value);
  if (!validId(scope.bandId || scope.ownerUid) || !validId(setlistId) || (cursor !== undefined && !validId(cursor))) {
    throw new functions.https.HttpsError("invalid-argument", "Valid scope, setlistId, and cursor are required.");
  }
  await refuseDemo(request, "list event links");
  const band = await requireScopeWriter(scope, uid);
  const setlist = await loadSetlist(scope, setlistId);
  let query = db.collection("eventShares")
    .where(scope.bandId ? "bandId" : "ownerUid", "==", scope.bandId || scope.ownerUid)
    .where("setlistId", "==", setlistId)
    .orderBy(admin.firestore.FieldPath.documentId())
    .limit(51);
  if (cursor !== undefined) query = query.startAfter(cursor);
  const snap = await query.get();
  const hasMore = snap.docs.length > 50;
  const docs = snap.docs.slice(0, 50);
  const people = (setlist.eventKit && setlist.eventKit.people) || [];
  const creators = await creatorNames(band, docs.map((doc) => doc.data().createdBy));
  const shares = docs.map((doc) => {
    const data = doc.data();
    const person = people.find((p) => p && p.id === data.participantId);
    const expired = !!data.expiresAt && Date.parse(data.expiresAt) <= Date.now();
    return { tokenId: doc.id, participantId: data.participantId || "",
      name: person ? person.name || "" : "", role: person ? person.role || "" : "",
      access: person ? sanitizeAccess(person.access) : {}, createdAt: data.createdAt || null,
      expiresAt: data.expiresAt || null,
      createdByName: creators.get(data.createdBy) || "",
      // The band may want to end links of somebody who is not in it any more.
      createdByLeft: !!data.createdBy && !belongsToScope(scope, band, data.createdBy),
      openCount: data.openCount || 0, lastOpenedAt: data.lastOpenedAt || null,
      state: data.revoked ? "revoked" : expired ? "expired" : person ? "active" : "unavailable" };
  });
  return { shares, hasMore, nextCursor: hasMore ? docs[docs.length - 1].id : null };
});

// ---------------------------------------------------------------------------
// Reading an event
// ---------------------------------------------------------------------------

/** The grant for whoever is asking. Band members see everything. */
async function resolveViewer({ token, bandId, ownerUid, setlistId, uid }) {
  if (token) {
    const share = await resolveToken(token);
    const scope = parseScope(share);
    const setlist = await loadSetlist(scope, share.setlistId);
    const people = (setlist.eventKit && setlist.eventKit.people) || [];
    const person = people.find((p) => p && p.id === share.participantId);
    if (!person) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "This link is no longer valid.",
      );
    }
    return {
      scope,
      setlistId: share.setlistId,
      setlist,
      access: sanitizeAccess(person.access),
      canSuggest: person.canSuggest === true,
      name: person.name || "",
      tokenId: share.tokenId,
      // May be set: a signed-in person can open a link. Both identities are
      // then used to find the suggestions they made either side of signing in.
      uid: uid || null,
    };
  }

  if (!uid) {
    throw new functions.https.HttpsError(
      "unauthenticated",
      "Sign in or use a share link.",
    );
  }
  const scope = parseScope({ bandId, ownerUid });
  if (!setlistId) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "setlistId is required.",
    );
  }

  const band = scope.bandId ? await loadBand(scope.bandId) : null;
  const setlist = await loadSetlist(scope, setlistId);

  if (belongsToScope(scope, band, uid)) {
    return {
      scope,
      setlistId,
      setlist,
      access: fullAccess(),
      canSuggest: false,
      isMember: true,
      uid,
    };
  }

  // The grant document, NOT the roster on the setlist. The roster is display
  // data on a document clients rewrite; the grant is the authority.
  const grant = await loadGrant(scope, setlistId, uid);
  if (!grant || Object.keys(grant.access).length === 0) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "You do not have access to this event.",
    );
  }
  const people = (setlist.eventKit && setlist.eventKit.people) || [];
  const person = people.find((p) => p && p.id === grant.participantId);
  return {
    scope,
    setlistId,
    setlist,
    access: grant.access,
    canSuggest: grant.canSuggest === true,
    name: (person && person.name) || "",
    uid,
  };
}

const canView = (access, area) =>
  access[area] === "view" || access[area] === "edit";

/**
 * The ONE read path for an event, for members, signed-in guests and anonymous
 * link holders alike.
 *
 * Areas the caller cannot see are OMITTED from the response, not flagged —
 * that is the difference between scoping and hiding.
 *
 * Song content comes from here rather than from a direct Firestore read
 * because security rules cannot express "only the songs in this setlist":
 * rules can get() a known path but cannot scan a collection. Granting a guest
 * the band's songs collection would hand them the entire pool.
 */
/**
 * The suggestions this viewer themselves submitted, newest first.
 *
 * Identity is the share token for an anonymous holder and the uid for someone
 * signed in — a claimed link produces both, so a person keeps sight of what
 * they asked for before signing in. A band member sees the whole inbox through
 * the subcollection and gets nothing extra here.
 */
async function ownSuggestions(viewer) {
  if (viewer.isMember) return [];
  const col = setlistRef(viewer.scope, viewer.setlistId).collection(
    "suggestions",
  );
  const queries = [];
  if (viewer.tokenId) {
    queries.push(col.where("shareTokenId", "==", viewer.tokenId).get());
  }
  if (viewer.uid) {
    queries.push(col.where("authorUid", "==", viewer.uid).get());
  }
  if (!queries.length) return [];
  const snaps = await Promise.all(queries);
  const byId = new Map();
  for (const snap of snaps) {
    for (const doc of snap.docs) {
      const d = doc.data();
      // Deliberately no authorUid and no shareTokenId: the caller already knows
      // who they are, and echoing a token back widens where it can leak.
      byId.set(doc.id, {
        id: doc.id,
        type: d.type || "note",
        songId: d.songId || null,
        text: d.text || "",
        status: d.status || "open",
        createdAt: d.createdAt || null,
        resolvedAt: d.resolvedAt || null,
        ...(validProposal(d.proposal, d.type) ? { proposal: d.proposal } : {}),
        ...(d.candidate && typeof d.candidate.title === "string" ? {
          candidate: { title: d.candidate.title },
        } : {}),
      });
    }
  }
  return [...byId.values()].sort((a, b) =>
    String(b.createdAt).localeCompare(String(a.createdAt)),
  );
}

exports.getEventView = functions.https.onCall(async (request) => {
  const { token, bandId, ownerUid, setlistId } = request.data || {};
  const viewer = await resolveViewer({
    token: cleanString(token),
    bandId: cleanString(bandId),
    ownerUid: cleanString(ownerUid),
    setlistId: cleanString(setlistId),
    uid: request.auth ? request.auth.uid : null,
  });

  const { setlist, access } = viewer;
  const kit = setlist.eventKit || {};
  const view = {
    ...viewer.scope,
    setlistId: viewer.setlistId,
    name: setlist.name || "",
    viewer: {
      name: viewer.name || "",
      canSuggest: viewer.canSuggest,
      access,
    },
  };

  if (canView(access, "eventInfo")) {
    view.eventDateTime = setlist.eventDateTime || null;
    view.eventLocation = setlist.eventLocation || null;
    view.description = setlist.description || null;
  }

  // Keep break dividers: they are part of the running order a venue reads.
  const items = (setlist.items || []).filter(Boolean);
  let songs = [];
  if (canView(access, "runningOrder")) {
    const fingerprint = proposalFingerprint(setlist.items);
    view.runningOrder = fingerprint
      ? { ready: true, items: setlist.items.map((i) => ({
        id: i.id,
        songId: i.songId || null,
        type: i.type || "song",
        tuningPresetId: i.tuningPresetId ?? null,
        breakType: i.breakType ?? null,
        breakLabel: i.breakLabel ?? null,
        performerIds: i.performerIds ?? [],
      })), baseFingerprint: fingerprint }
      : { ready: false, items: null, baseFingerprint: null };
    const all = items.filter((i) => i.type !== "break" && i.songId);
    // Capped and SAID so: a silently short list reads as "the band only has
    // nine songs" to whoever is holding the running order at the venue.
    const wanted = all.slice(0, MAX_EVENT_SONGS);
    view.songsTruncated = all.length > wanted.length;
    // One round trip for the whole event instead of one per song. getAll
    // rejects an empty argument list, so guard it.
    const songsCollection = scopeRef(viewer.scope).collection("songs");
    const docs = wanted.length
      ? await db.getAll(...wanted.map((i) => songsCollection.doc(i.songId)))
      : [];
    const full = canView(access, "songDetail");
    songs = docs
      .map((d, index) => {
        if (!d.exists) return null;
        const s = d.data();
        const mat = s.materialized || s;
        // Titles always; the chart only for someone who plays it. A wedding
        // couple asked for their first dance, not a transposition.
        const base = {
          id: d.id,
          title: mat.title || "",
          artist: mat.artist || "",
        };
        if (!full) return base;
        return {
          ...base,
          // This gig's key and tempo, as GigOverride in the app does for
          // the band. On the song, so installed app versions show it too.
          ourKey: wanted[index].keyOverride || mat.ourKey || null,
          ourBPM: wanted[index].bpmOverride || mat.ourBPM || null,
          notes: mat.notes || null,
          sections: mat.sections || [],
        };
      })
      .filter(Boolean);
    view.items = items.map((i) => ({
      id: i.id,
      songId: i.songId || null,
      type: i.type || "song",
      breakType: i.breakType || null,
      breakLabel: i.breakLabel || null,
      // Tells two entries of one song apart when they differ in key or tempo.
      ...(full && i.keyOverride ? { keyOverride: i.keyOverride } : {}),
      ...(full && i.bpmOverride ? { bpmOverride: i.bpmOverride } : {}),
    }));
    view.songs = songs;
  }

  const band = viewer.scope.bandId ? await loadBand(viewer.scope.bandId) : null;
  const isWriter = viewer.uid && (viewer.uid === viewer.scope.ownerUid ||
    (band && [...(band.adminUids || []), ...(band.editorUids || [])].includes(viewer.uid)));
  if (isWriter || (viewer.canSuggest && view.runningOrder && view.runningOrder.ready)) {
    const publication = await setlistRef(viewer.scope, viewer.setlistId)
      .collection("eventPublication").doc("candidates").get();
    const candidates = publication.exists ? publication.data().candidates || [] : [];
    const docs = candidates.length ? await db.getAll(...candidates.map((entry) =>
      scopeRef(viewer.scope).collection("songs").doc(entry.id))) : [];
    view.suggestionCandidates = candidates.filter((entry, index) => docs[index].exists)
      .map(({ id, title, artist }) => ({ id, title, artist }));
  }

  // The person's OWN suggestions and what the band decided about them.
  //
  // The suggestions subcollection is readable only by band members, so without
  // this "the band decides" is invisible to the person who asked — and an
  // anonymous link holder has no uid for a security rule to match on at all.
  // Returning them here is the only path that works for both.
  view.mySuggestions = await ownSuggestions(viewer);

  if (canView(access, "stage")) view.stage = kit.stage || {};
  if (canView(access, "rider")) view.rider = kit.rider || [];
  // The roster is part of event info: who else is on the gig, names and roles
  // only — never anyone's uid or their grant.
  if (canView(access, "eventInfo")) {
    view.people = (kit.people || []).map((p) => ({
      id: p.id,
      name: p.name || "",
      role: p.role || "",
    }));
  }

  const live = await setlistRef(viewer.scope, viewer.setlistId)
    .collection("eventPublication").doc("live").get();
  if (live.exists) {
    const session = await db.collection("liveSessions").doc(live.data().sessionId).get();
    if (session.exists && isSessionLive(session.data())) view.liveSessionId = session.id;
  }
  // The band trying out its own link is not the guest opening it.
  if (viewer.tokenId && !belongsToScope(viewer.scope, band, viewer.uid)) {
    try {
      await db.collection("eventShares").doc(viewer.tokenId).update({
        openCount: admin.firestore.FieldValue.increment(1),
        lastOpenedAt: new Date().toISOString(),
      });
    } catch (e) {
      // The guest still gets the event when the count cannot be kept.
      console.warn(`getEventView: open not counted: ${e.message}`);
    }
  }
  return view;
});

// ---------------------------------------------------------------------------
// Claiming a link
// ---------------------------------------------------------------------------

/**
 * Bind a share link to the signed-in account: the link → sign in → edit path.
 *
 * After this the person appears in the grant arrays, so the security rules let
 * them read the live setlist and write their own area directly, without going
 * through a callable for every keystroke.
 *
 * The owner and the band's own members already have the event. For them nothing
 * is bound, so the link stays free for the guest it was made for.
 */
exports.claimEventShare = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  await refuseDemo(request, "join an event");
  const token = cleanString((request.data || {}).token);

  // Read-check-write in one transaction so two people opening the same link
  // cannot both pass the "unclaimed" check (last write used to win).
  const { share, scope, next, index, setlist, belongs } = await db.runTransaction(async (tx) => {
    const share = await resolveToken(token, tx);
    const scope = parseScope(share);
    const ref = setlistRef(scope, share.setlistId);
    const snap = await tx.get(ref);
    if (!snap.exists) {
      throw new functions.https.HttpsError("not-found", "Event not found.");
    }
    const band = scope.bandId ? (await tx.get(scopeRef(scope))).data() : null;
    if (belongsToScope(scope, band, uid)) return { share, scope, belongs: true };
    const data = snap.data();
    const revoked = await revokedClaims(scope, share.setlistId, tx);
    const people = withoutRevoked((data.eventKit && data.eventKit.people) || [], revoked);
    const i = people.findIndex((p) => p && p.id === share.participantId);
    if (i < 0) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "This link is no longer valid.",
      );
    }
    const claimedBy = cleanString(people[i].uid);
    if (claimedBy && claimedBy !== uid) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "This link has already been claimed by someone else.",
      );
    }
    // A new link given to the same person lets them back in.
    for (const old of revoked.get(claimKey(share.participantId, uid)) || []) {
      tx.update(old, { revokedUid: admin.firestore.FieldValue.delete() });
    }
    const n = people.slice();
    n[i] = { ...people[i], uid };
    const clean = n.map((p) => ({ ...p, access: sanitizeAccess(p.access) }));
    tx.update(ref, {
      "eventKit.people": clean,
      updatedAt: new Date().toISOString(),
    });
    return { share, scope, next: clean, index: i, setlist: data };
  });
  if (belongs) {
    return { ...scope, setlistId: share.setlistId, access: fullAccess() };
  }
  await writeGrants(scope, share.setlistId, next, setlist);

  return {
    ...scope,
    setlistId: share.setlistId,
    access: sanitizeAccess(next[index].access),
  };
});

// ---------------------------------------------------------------------------
// Suggestions
// ---------------------------------------------------------------------------

/**
 * A proposed change from someone who cannot make it.
 *
 * Deliberately one mechanism for every case: a wedding couple reordering or
 * asking for a song, and a venue asking to swap a track or a word for the
 * censor, are all "a note about the event or one song, optionally proposing an
 * action". The band accepts or declines.
 */
exports.submitSuggestion = functions.https.onCall(async (request) => {
  await refuseDemo(request, "suggest changes");
  const { token, bandId, ownerUid, setlistId, type, songId, text, proposal } = request.data || {};
  const viewer = await resolveViewer({
    token: cleanString(token),
    bandId: cleanString(bandId),
    ownerUid: cleanString(ownerUid),
    setlistId: cleanString(setlistId),
    uid: request.auth ? request.auth.uid : null,
  });

  if (!viewer.isMember && !viewer.canSuggest) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "You cannot suggest changes to this event.",
    );
  }
  const kind = cleanString(type) || "note";
  if (!SUGGESTION_TYPES.includes(kind)) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      `Unknown suggestion type "${kind}".`,
    );
  }
  const body = cleanString(text);
  if (!body && kind === "note") {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "A note needs some text.",
    );
  }

  const hasProposal = Object.prototype.hasOwnProperty.call(request.data || {}, "proposal");
  if (kind === "note" && hasProposal) {
    throw new functions.https.HttpsError("invalid-argument", "Notes cannot include a proposal.");
  }
  if (kind !== "note" && hasProposal && !validProposal(proposal, kind)) {
    throw new functions.https.HttpsError("invalid-argument", "A valid typed proposal is required.");
  }
  if (hasProposal) {
    const items = viewer.setlist.items;
    const fingerprint = proposalFingerprint(items);
    if (!fingerprint || fingerprint !== proposal.baseFingerprint) {
      throw new functions.https.HttpsError("failed-precondition", "Running order changed or has ambiguous identities.");
    }
    if (kind === "remove" && !items.some((item) => item.id === proposal.itemId && (item.type || "song") === "song")) {
      throw new functions.https.HttpsError("failed-precondition", "Removal target is unavailable.");
    }
    if (kind === "reorder" && (proposal.itemIds.length !== items.length || !proposal.itemIds.every((id) => items.some((item) => item.id === id)))) {
      throw new functions.https.HttpsError("failed-precondition", "Reorder must include every current item exactly once.");
    }
    if (kind === "add") {
      if (proposal.beforeItemId !== undefined && !items.some((item) => item.id === proposal.beforeItemId)) {
        throw new functions.https.HttpsError("failed-precondition", "Insertion anchor is unavailable.");
      }
    }
  }

  const id = crypto.randomUUID();
  await db.runTransaction(async (tx) => {
    if (hasProposal && kind === "add") {
      const publication = await tx.get(setlistRef(viewer.scope, viewer.setlistId)
        .collection("eventPublication").doc("candidates"));
      const candidates = publication.exists ? publication.data().candidates || [] : [];
      const song = await tx.get(scopeRef(viewer.scope).collection("songs").doc(proposal.songId));
      if (!candidates.some((entry) => entry.id === proposal.songId) || !song.exists) {
        throw new functions.https.HttpsError("failed-precondition", "Proposed song is unavailable.");
      }
    }
    // Publication checks, quota use and creation commit together.
    if (viewer.tokenId) {
      const shareRef = db.collection("eventShares").doc(viewer.tokenId);
      const snap = await tx.get(shareRef);
      const used = (snap.exists && snap.data().suggestionCount) || 0;
      if (used >= MAX_SUGGESTIONS_PER_TOKEN) {
        throw new functions.https.HttpsError("resource-exhausted", "This link has reached its suggestion limit.");
      }
      tx.update(shareRef, { suggestionCount: used + 1 });
    }
    tx.set(setlistRef(viewer.scope, viewer.setlistId).collection("suggestions").doc(id), {
      id,
      type: kind,
      songId: cleanString(songId) || null,
      text: body.slice(0, 2000),
      ...(hasProposal ? { proposal } : {}),
      // Attributed to the name the band assigned when sharing, so an anonymous
      // link still produces "Sputnik — Ana asked to…" rather than a bare token.
      authorName: viewer.name || "Guest",
      authorUid: request.auth ? request.auth.uid : null,
      shareTokenId: viewer.tokenId || null,
      status: "open",
      createdAt: new Date().toISOString(),
    });
  });

  return { id };
});

/** Band-side accept/decline, with typed proposals applied atomically. */
exports.resolveSuggestion = functions.https.onCall(async (request) => {
  const uid = requireAuth(request);
  const scope = parseScope(request.data);
  const { setlistId, suggestionId, accept } = request.data || {};
  const safeId = (value) => typeof value === "string" && value.length > 0 && !value.includes("/");
  if (!safeId(setlistId) || !safeId(suggestionId) || typeof accept !== "boolean") {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "Valid setlistId, suggestionId, and boolean accept are required.",
    );
  }
  await refuseDemo(request, "resolve suggestions");
  const parentRef = setlistRef(scope, setlistId);
  const suggestionRef = parentRef.collection("suggestions").doc(suggestionId);
  const newItemId = crypto.randomUUID();
  return db.runTransaction(async (tx) => {
    const [parentSnap, suggestionSnap, bandSnap] = await Promise.all([
      tx.get(parentRef), tx.get(suggestionRef), scope.bandId ? tx.get(scopeRef(scope)) : Promise.resolve(null),
    ]);
    if (scope.bandId) {
      if (!bandSnap.exists) throw new functions.https.HttpsError("not-found", "Band not found.");
      requireBandWriter(bandSnap.data(), uid);
    } else if (uid !== scope.ownerUid) {
      throw new functions.https.HttpsError("permission-denied", "Only the owner can manage personal event sharing.");
    }
    if (!parentSnap.exists || !suggestionSnap.exists) {
      throw new functions.https.HttpsError("not-found", "Event or suggestion not found.");
    }
    const suggestion = suggestionSnap.data();
    if (suggestion.status !== "open") {
      throw new functions.https.HttpsError("failed-precondition", "Suggestion is no longer open.");
    }
    const updates = { status: accept ? "accepted" : "declined", resolvedBy: uid, resolvedAt: new Date().toISOString() };
    let contentUpdates;
    if (accept && suggestion.proposal !== undefined) {
      const proposal = suggestion.proposal;
      if (!SUGGESTION_TYPES.includes(suggestion.type) || suggestion.type === "note" || !validProposal(proposal, suggestion.type)) {
        throw new functions.https.HttpsError("failed-precondition", "Malformed typed proposal.");
      }
      const setlist = parentSnap.data();
      const items = setlist.items;
      const fingerprint = proposalFingerprint(items);
      if (!fingerprint || fingerprint !== proposal.baseFingerprint) {
        throw new functions.https.HttpsError("failed-precondition", "Running order changed or has ambiguous identities.");
      }
      const next = items.slice();
      if (suggestion.type === "remove") {
        const index = next.findIndex((item) => item.id === proposal.itemId && (item.type || "song") === "song");
        if (index < 0) throw new functions.https.HttpsError("failed-precondition", "Removal target is unavailable.");
        next.splice(index, 1);
      } else if (suggestion.type === "reorder") {
        if (proposal.itemIds.length !== items.length || !proposal.itemIds.every((id) => fingerprint && items.some((item) => item.id === id))) {
          throw new functions.https.HttpsError("failed-precondition", "Reorder must include every current item exactly once.");
        }
        const byId = new Map(items.map((item) => [item.id, item]));
        next.splice(0, next.length, ...proposal.itemIds.map((id) => byId.get(id)));
      } else if (suggestion.type === "add") {
        const songRef = scopeRef(scope).collection("songs").doc(proposal.songId);
        const songSnap = await tx.get(songRef);
        if (!songSnap.exists) throw new functions.https.HttpsError("failed-precondition", "Proposed song is unavailable.");
        const item = { id: newItemId, songId: proposal.songId, type: "song" };
        if (proposal.beforeItemId === undefined) next.push(item);
        else {
          const index = next.findIndex((entry) => entry.id === proposal.beforeItemId);
          if (index < 0) throw new functions.https.HttpsError("failed-precondition", "Insertion anchor is unavailable.");
          next.splice(index, 0, item);
        }
      }
      contentUpdates = {
        items: next,
        songIds: next.filter((item) => (item.type || "song") === "song").map((item) => item.songId),
        updatedAt: updates.resolvedAt,
        // The app numbers its edits: one that waits offline is then out of date.
        rev: admin.firestore.FieldValue.increment(1),
      };
    }
    tx.update(suggestionRef, updates);
    if (contentUpdates) tx.update(parentRef, contentUpdates);
    return { status: updates.status };
  });
});

// ---------------------------------------------------------------------------
// Keeping the two derived records honest
// ---------------------------------------------------------------------------

/**
 * Core of the setlist trigger, injectable for tests.
 *
 * Keep roster access, invite details and deletion in sync:
 *
 *  DELETE — Firestore does not cascade. Deleting a setlist leaves its `grants`
 *  subcollection and every `users/{uid}/eventInvites/{setlistId}` behind. The
 *  guest keeps seeing a phantom event, and an orphaned grant would silently
 *  authorise anyone if that setlist id were ever reused.
 *
 *  ROSTER — explicit uid/access changes rewrite grants and remove revoked
 *  guests from the invite index. Derived writes never touch the setlist.
 *
 *  UPDATE — the invite index carries a snapshot of the event's name, date and
 *  venue so a guest's list needs no access to the band's collection. Written
 *  only when the roster changed, it goes stale the moment the band moves the
 *  gig — and a guest reading yesterday's call time is the worst kind of stale.
 */
async function syncEventGrants(scope, setlistId, { before, after }) {
  // Missing people is an old-app payload, not an explicit roster removal.
  const roster = (people) => JSON.stringify(
    grantedParticipants(people)
      .map((p) => ({
        uid: p.uid,
        access: Object.fromEntries(
          Object.entries(p.access).sort(([a], [b]) => a.localeCompare(b)),
        ),
      }))
      .sort((a, b) => a.uid.localeCompare(b.uid)),
  );
  const people = after && after.eventKit && after.eventKit.people;
  if (Array.isArray(people) &&
      roster(people) !== roster(before && before.eventKit && before.eventKit.people)) {
    // Triggers are not delivered in order: an older "guest added" event can
    // run after the removal, so grants follow the stored roster, not `after`.
    // shortcut: read and write are not one transaction, fix if two roster
    // edits within the same moment ever leave a wrong grant.
    const snap = await setlistRef(scope, setlistId).get();
    const current = snap.data();
    const currentPeople = current && current.eventKit && current.eventKit.people;
    if (!Array.isArray(currentPeople)) return { deleted: 0, refreshed: 0 };
    const existing = await setlistRef(scope, setlistId).collection("grants").get();
    const allowed = withoutRevoked(currentPeople, await revokedClaims(scope, setlistId));
    const granted = await writeGrants(scope, setlistId, allowed, current);
    const wanted = new Set(granted.map((p) => p.uid));
    return {
      deleted: existing.docs.filter((doc) => !wanted.has(doc.id)).length,
      refreshed: granted.length,
    };
  }

  if (!after) {
    // Undo on a swipe-delete writes the setlist back, and triggers are not
    // delivered in order: this delete can run after the restore. Purging then
    // would strip the restored setlist of its grants, links and suggestions.
    const now = await setlistRef(scope, setlistId).get();
    if (now.exists) return { deleted: 0, refreshed: 0 };
    await purgeSetlistLeftovers(scope, setlistId);
  }

  const grantsCol = setlistRef(scope, setlistId).collection("grants");
  const grants = await grantsCol.get();
  if (grants.empty) return { deleted: 0, refreshed: 0 };

  const batch = db.batch();

  if (!after) {
    for (const doc of grants.docs) {
      batch.delete(doc.ref);
      batch.delete(inviteRef(doc.id, setlistId));
    }
    await batch.commit();
    return { deleted: grants.size, refreshed: 0 };
  }

  const changed = ["name", "eventDateTime", "eventLocation"].some(
    (field) => (before || {})[field] !== after[field],
  );
  if (!changed) return { deleted: 0, refreshed: 0 };

  for (const doc of grants.docs) {
    batch.set(
      inviteRef(doc.id, setlistId),
      {
        name: after.name || "",
        eventDateTime: after.eventDateTime || null,
        eventLocation: after.eventLocation || null,
        updatedAt: new Date().toISOString(),
      },
      { merge: true },
    );
  }
  await batch.commit();
  return { deleted: 0, refreshed: grants.size };
}

/**
 * Everything a deleted setlist leaves behind besides its grants (the caller
 * handles those): its suggestions, its published live/candidate state and the
 * share links pointing at it. Firestore never cascades a delete, so without
 * this they stay readable to nobody and billed forever, and a share token for
 * the gone setlist keeps resolving until it expires.
 */
async function purgeSetlistLeftovers(scope, setlistId) {
  const ref = setlistRef(scope, setlistId);
  for (const sub of ["suggestions", "eventPublication"]) {
    await db.recursiveDelete(ref.collection(sub));
  }
  // Single-field query (auto-indexed); the scope is checked in memory.
  const shares = await db
    .collection("eventShares")
    .where("setlistId", "==", setlistId)
    .get();
  const inScope = shares.docs.filter((doc) => shareInScope(doc.data(), scope));
  await Promise.all(inScope.map((doc) => doc.ref.delete()));
}

/**
 * The app deletes a setlist at once and offers Undo for a few seconds after
 * (showAppSnackBar in lib/utils/snackbar.dart; several deletes in a row queue
 * up). Undo writes back only the setlist, so nothing around it may be cleaned
 * up while it can still come: the delete trigger waits, then syncEventGrants
 * checks that the setlist is still gone.
 * An object so tests can set the wait to 0.
 */
const setlistPurge = { delayMs: 60 * 1000 };
const SETLIST_TRIGGER_OPTIONS = { timeoutSeconds: 180 };

async function waitOutUndo(change) {
  if (change.after.exists) return;
  await new Promise((resolve) => setTimeout(resolve, setlistPurge.delayMs));
}

/**
 * Cascade-clean and refresh the derived grant records whenever a band setlist
 * changes. A trigger rather than code in the delete paths because there are
 * several writers — two Dart save paths, the MCP tools, and the admin SDK — and
 * only a trigger catches all of them.
 */
exports.onBandSetlistWritten = functionsV1.runWith(SETLIST_TRIGGER_OPTIONS).firestore
  .document("bands/{bandId}/setlists/{setlistId}")
  .onWrite(async (change, context) => {
    const { bandId, setlistId } = context.params;
    await waitOutUndo(change);
    const out = await syncEventGrants({ bandId }, setlistId, {
      before: change.before.exists ? change.before.data() : null,
      after: change.after.exists ? change.after.data() : null,
    });
    if (out.deleted || out.refreshed) {
      console.log(
        `onBandSetlistWritten ${bandId}/${setlistId}: ` +
          `deleted ${out.deleted}, refreshed ${out.refreshed}`,
      );
    }
  });

exports.onUserSetlistWritten = functionsV1.runWith(SETLIST_TRIGGER_OPTIONS).firestore
  .document("users/{ownerUid}/setlists/{setlistId}")
  .onWrite(async (change, context) => {
    const { ownerUid, setlistId } = context.params;
    await waitOutUndo(change);
    const out = await syncEventGrants({ ownerUid }, setlistId, {
      before: change.before.exists ? change.before.data() : null,
      after: change.after.exists ? change.after.data() : null,
    });
    if (out.deleted || out.refreshed) {
      console.log(
        `onUserSetlistWritten ${ownerUid}/${setlistId}: ` +
          `deleted ${out.deleted}, refreshed ${out.refreshed}`,
      );
    }
  });

/**
 * Every grant in a scope, cleared before deleting its band or personal owner.
 * Firestore does not cascade, so each guest's invite must be removed too.
 */
async function purgeScopeGrants(scope) {
  const setlists = await scopeRef(scope).collection("setlists").get();
  let removed = 0;
  for (const setlist of setlists.docs) {
    const grants = await setlist.ref.collection("grants").get();
    if (grants.empty) continue;
    const batch = db.batch();
    for (const grant of grants.docs) {
      batch.delete(grant.ref);
      batch.delete(inviteRef(grant.id, setlist.id));
      removed += 1;
    }
    await batch.commit();
  }
  return removed;
}

async function purgeBandGrants(bandId) {
  return purgeScopeGrants({ bandId });
}

async function purgePersonalEventGrants(ownerUid) {
  await purgeScopeGrants({ ownerUid });
  const shares = await db
    .collection("eventShares")
    .where("ownerUid", "==", ownerUid)
    .get();
  await Promise.all(shares.docs.map((doc) => doc.ref.delete()));
}

/**
 * Every grant HELD BY one person, cleared. Used on account deletion.
 *
 * Driven from the user's own invite index rather than a collection-group query,
 * so it needs no extra index and cannot miss a band the query would not reach.
 * Must run BEFORE the user document is recursively deleted, or the index that
 * says where their grants live is already gone.
 */
async function purgeUserGrants(uid) {
  const invites = await db
    .collection("users")
    .doc(uid)
    .collection("eventInvites")
    .get();
  if (invites.empty) return 0;
  const batch = db.batch();
  for (const invite of invites.docs) {
    const { bandId, ownerUid, setlistId } = invite.data();
    if ((bandId || ownerUid) && setlistId) {
      batch.delete(grantRef(parseScope({ bandId, ownerUid }), setlistId, uid));
    }
    batch.delete(invite.ref);
  }
  await batch.commit();
  return invites.size;
}

/**
 * Everything a deleted band leaves behind. A band document can go three ways
 * (the last member leaving, an account deletion emptying it, an admin deleting
 * it from the app), and Firestore cascades none of them, so this runs from the
 * delete trigger and catches all three:
 *  - every event grant, with each guest's invite (purgeBandGrants);
 *  - share links for the band's events;
 *  - each former member's personal band ref (users/{uid}/bands/{bandId}), so
 *    the band does not linger in their list;
 *  - the subcollections (songs, setlists, rehearsals, …): recursiveDelete
 *    reaches them even though the band document is already gone;
 *  - the band avatar and band Song Lab audio in Storage, best effort.
 * Every step is idempotent, so a trigger retry or a second caller is harmless.
 * getBucket is injectable for tests.
 */
async function purgeDeletedBand(bandId, band = {}, { getBucket } = {}) {
  const removed = await purgeBandGrants(bandId);

  const shares = await db
    .collection("eventShares")
    .where("bandId", "==", bandId)
    .get();
  await Promise.all(shares.docs.map((doc) => doc.ref.delete()));

  const formerMembers = new Set([
    ...(Array.isArray(band.memberUids) ? band.memberUids : []),
    ...(Array.isArray(band.members) ? band.members : [])
      .map((m) => m && m.uid)
      .filter(Boolean),
  ]);
  await Promise.all([...formerMembers].map((uid) =>
    db.collection("users").doc(uid).collection("bands").doc(bandId).delete(),
  ));

  await db.recursiveDelete(db.collection("bands").doc(bandId));

  try {
    const bucket = (getBucket || (() => admin.storage().bucket()))();
    await bucket.file(`band_avatars/${bandId}`).delete({ ignoreNotFound: true });
    await bucket.deleteFiles({ prefix: `lab_audio/band/${bandId}/` });
  } catch (e) {
    // A leftover file is recoverable by hand; failing the trigger is not useful.
    console.warn(`onBandDeleted ${bandId}: storage cleanup failed: ${e.message}`);
  }
  return removed;
}

/** Cascade a band's leftovers when the band document itself is deleted. */
exports.onBandDeleted = functionsV1.firestore
  .document("bands/{bandId}")
  .onDelete(async (snap, context) => {
    const removed = await purgeDeletedBand(context.params.bandId, snap.data() || {});
    console.log(`onBandDeleted ${context.params.bandId}: purged ${removed} grant(s)`);
  });

// Exported for tests.
exports.purgeBandGrants = purgeBandGrants;
exports.purgeDeletedBand = purgeDeletedBand;
exports.purgeUserGrants = purgeUserGrants;
exports.purgePersonalEventGrants = purgePersonalEventGrants;
exports.grantedParticipants = grantedParticipants;
exports.writeGrants = writeGrants;
exports.loadGrant = loadGrant;
exports.syncEventGrants = syncEventGrants;
exports.setlistPurge = setlistPurge;
exports.sanitizeAccess = sanitizeAccess;
exports.AREAS = AREAS;
exports.MAX_EVENT_SONGS = MAX_EVENT_SONGS;
exports.MAX_SUGGESTIONS_PER_TOKEN = MAX_SUGGESTIONS_PER_TOKEN;
exports.SHARE_TTL_DAYS = SHARE_TTL_DAYS;
