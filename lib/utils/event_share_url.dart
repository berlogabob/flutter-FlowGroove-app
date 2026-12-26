/// The capability stays in the fragment, away from web server logs.
String eventShareUrl(String token) =>
    'https://flowgroove.app/event#t=${Uri.encodeQueryComponent(token)}';

/// `https://flowgroove.app/live?s=<id>` — follower link for a live session. A
/// real path, so that Android can hand it to the app; the site page at /live
/// sends a browser on to the web app.
String liveSessionUrl(String id) =>
    'https://flowgroove.app/live?s=${Uri.encodeQueryComponent(id)}';
