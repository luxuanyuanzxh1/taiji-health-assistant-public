/// Removes presentation markup while retaining ordinary punctuation and text.
String plainReply(String text) => text
    .replaceAll(RegExp(r'\*+'), '')
    .replaceAll(RegExp(r'^[ \t]*-{3,}[ \t]*$', multiLine: true), '')
    .replaceAll(RegExp(r'^[ \t]*-+[ \t]+', multiLine: true), '')
    .replaceAll(RegExp(r'^\s*#{1,6}\s+', multiLine: true), '')
    .replaceAll('`', '')
    .trim();
