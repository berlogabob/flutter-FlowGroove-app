const functions = require("firebase-functions");

exports.serverTimeHandler = () => ({ ms: Date.now() });
exports.serverTime = functions.https.onCall(() => exports.serverTimeHandler());
