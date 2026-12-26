/**
 * Firebase Cloud Functions entry point.
 *
 * This file only wires module exports. Implementations live under `src/`:
 *   - src/telegram/  — Telegram bot (webhook + handlers + services)
 *   - src/canonical  — canonical song matching
 *   - src/bands      — band membership
 *   - src/avatars    — avatar import callable
 *   - src/rehearsals — rehearsal plan notifications + actions
 *   - src/metadata   — shared third-party metadata resolver (app + agents)
 *
 * apiProxy is gone: it was an unauthenticated CORS shim
 * (Access-Control-Allow-Origin: *) fronting Deezer and lyrics.ovh for the web
 * build. Both now run server-side inside src/metadata/resolver.js, so it had no
 * consumers and only offered an open relay.
 */

// Telegram bot webhook
const telegram = require("./src/telegram/webhook");
exports.telegramWebhook = telegram.telegramWebhook;
exports.createTelegramLinkToken =
  require("./src/telegram/linkToken").createTelegramLinkToken;

// Canonical song
const canonical = require("./src/canonical");
exports.ensureCanonicalSong = canonical.ensureCanonicalSong;
exports.updateCanonicalSong = canonical.updateCanonicalSong;

// Firestore does not cascade: a deleted song would leave its Song Lab behind.
const songCleanup = require("./src/song_cleanup");
exports.onUserSongWritten = songCleanup.onUserSongWritten;
exports.onBandSongWritten = songCleanup.onBandSongWritten;
exports.purgeDeletedSongs = songCleanup.purgeDeletedSongs;
exports.isRecordingUsed = require("./src/recordings").isRecordingUsed;

const metadataCallable = require("./src/metadata/callable");
exports.lookupTrackMetadata = metadataCallable.lookupTrackMetadata;

const time = require("./src/time");
exports.serverTime = time.serverTime;

// Band membership
const bands = require("./src/bands");
exports.joinBand = bands.joinBand;
exports.updateBandMember = bands.updateBandMember;
exports.getBandInviteInfo = bands.getBandInviteInfo;
exports.renewBandInvites = bands.renewBandInvites;

// Event participants: scoped access to ONE event for people who are not in the
// band (guest musicians, sound engineers, a venue, a client).
const events = require("./src/events");
exports.createEventShare = events.createEventShare;
exports.revokeEventShare = events.revokeEventShare;
exports.listEventShares = events.listEventShares;
exports.setEventSuggestionCandidate = events.setEventSuggestionCandidate;
exports.setEventLive = events.setEventLive;
exports.getEventView = events.getEventView;
exports.getMyLiveSessions = events.getMyLiveSessions;
exports.claimEventShare = events.claimEventShare;
exports.submitSuggestion = events.submitSuggestion;
exports.resolveSuggestion = events.resolveSuggestion;
// Firestore does not cascade: without this trigger a deleted setlist leaves
// orphaned grants and phantom invites, and a moved gig leaves guests reading
// yesterday's call time.
exports.onBandSetlistWritten = events.onBandSetlistWritten;
exports.onUserSetlistWritten = events.onUserSetlistWritten;
exports.onBandDeleted = events.onBandDeleted;

// Account deletion (server-authoritative; Google Play data-deletion requirement)
const account = require("./src/account");
exports.deleteAccount = account.deleteAccount;

// MCP endpoint: per-user API keys (callables) + the authenticated HTTP gateway.
const mcpKeys = require("./src/mcp/keys");
exports.createApiKey = mcpKeys.createApiKey;
exports.listApiKeys = mcpKeys.listApiKeys;
exports.revokeApiKey = mcpKeys.revokeApiKey;
const mcpGateway = require("./src/mcp/gateway");
exports.mcpGateway = mcpGateway.mcpGateway;
const mcpRemote = require("./src/mcp/remote");
exports.mcpRemote = mcpRemote.mcpRemote;

// Band avatar (server-authoritative; admin verified server-side)
const bandAvatar = require("./src/band_avatar");
exports.setBandAvatar = bandAvatar.setBandAvatar;
exports.removeBandAvatar = bandAvatar.removeBandAvatar;

// Avatars
const avatars = require("./src/avatars");
exports.importTelegramAvatar = avatars.importTelegramAvatar;
exports.importGoogleAvatar = avatars.importGoogleAvatar;

// Telegram sharing + notifications
const telegramShare = require("./src/telegram/share");
exports.shareToTelegram = telegramShare.shareToTelegram;

const telegramReminders = require("./src/telegram/reminders");
exports.onBandSetlistCreated = telegramReminders.onBandSetlistCreated;
exports.dailyEventReminder = telegramReminders.dailyEventReminder;
exports.onEventLiveLinked = require("./src/telegram/live_notify").onEventLiveLinked;

// Rehearsal plan notifications + actions
const rehearsals = require("./src/rehearsals");
exports.onRehearsalCreated = rehearsals.onRehearsalCreated;
exports.onRehearsalConfirmed = rehearsals.onRehearsalConfirmed;
exports.remindRehearsalVoters = rehearsals.remindRehearsalVoters;
