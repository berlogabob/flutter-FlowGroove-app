/// Tells the user that someone else changed the same thing ([what], e.g.
/// "tempo") while they were editing, and whose version is stored now.
String bothChangedMessage(Set<String> what) =>
    'Someone else also changed the ${what.join(', ')}. '
    'Your version was saved.';
