/// Origin for live-session links.
const String eventShareOrigin = 'https://app.flowgroove.app';

/// The capability stays in the fragment, away from web server logs.
String eventShareUrl(String token) =>
    'https://flowgroove.app/event#t=${Uri.encodeQueryComponent(token)}';

/// `https://app.flowgroove.app/#/live?s=<id>` — follower link for a live session.
String liveSessionUrl(String id) =>
    '$eventShareOrigin/#/live?s=${Uri.encodeQueryComponent(id)}';
