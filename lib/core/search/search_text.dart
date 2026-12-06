/// Forgiving text matching for search suggestions.
///
/// Everything here is pure so the ranking rules can be tested without a
/// device: case-, accent- and punctuation-insensitive matching, word-order
/// independence, leading-article folding, bounded typo tolerance and a
/// trigram fallback.
library;

const Set<String> _articles = {'the', 'a', 'an'};

const Map<String, String> _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
  'ç': 'c', 'č': 'c', 'ć': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e', 'ě': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'į': 'i',
  'ñ': 'n', 'ń': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
  'ř': 'r',
  'š': 's', 'ś': 's',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u',
  'ý': 'y', 'ÿ': 'y',
  'ž': 'z', 'ź': 'z', 'ż': 'z',
  'ß': 'ss', 'æ': 'ae', 'œ': 'oe',
};

String stripDiacritics(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    buffer.write(_accents[ch] ?? ch);
  }
  return buffer.toString();
}

/// Lowercase, accent-free, punctuation-free, single-spaced, leading article
/// dropped (only when more than one word remains).
String normalizeSearchText(String input) {
  var text = stripDiacritics(input.toLowerCase());
  text = text.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  if (text.isEmpty) return '';
  final words = text.split(' ').where((w) => w.isNotEmpty).toList();
  while (words.length > 1 && _articles.contains(words.first)) {
    words.removeAt(0);
  }
  return words.join(' ');
}

/// How many typos a word of this length may contain.
int allowedTypos(int length) => length >= 9 ? 2 : (length >= 4 ? 1 : 0);

/// Damerau-Levenshtein-bounded check: insert, delete, substitute and a
/// swapped pair all cost one edit, because "nartuo" for "naruto" is a slip a
/// person makes with one finger, not two mistakes.
bool withinEditDistance(String a, String b, int maxDistance) {
  if ((a.length - b.length).abs() > maxDistance) return false;
  if (a == b) return true;
  var twoBack = List<int>.filled(b.length + 1, 0);
  var previous = List<int>.generate(b.length + 1, (i) => i);
  var current = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    var rowMin = current[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      final del = previous[j] + 1;
      final ins = current[j - 1] + 1;
      final sub = previous[j - 1] + cost;
      var value = del < ins ? del : ins;
      if (sub < value) value = sub;
      if (i > 1 &&
          j > 1 &&
          a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        final transposed = twoBack[j - 2] + 1;
        if (transposed < value) value = transposed;
      }
      current[j] = value;
      if (value < rowMin) rowMin = value;
    }
    if (rowMin > maxDistance) return false;
    final oldest = twoBack;
    twoBack = previous;
    previous = current;
    current = oldest;
  }
  return previous[b.length] <= maxDistance;
}

Set<String> _trigrams(String text) {
  final padded = '  ${text.trim()} ';
  final out = <String>{};
  for (var i = 0; i + 3 <= padded.length; i++) {
    out.add(padded.substring(i, i + 3));
  }
  return out;
}

/// Dice coefficient over character trigrams, 0..1.
double trigramSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final left = _trigrams(a);
  final right = _trigrams(b);
  if (left.isEmpty || right.isEmpty) return 0;
  var shared = 0;
  for (final gram in left) {
    if (right.contains(gram)) shared++;
  }
  return 2 * shared / (left.length + right.length);
}

/// Ranking score for a title against a query, or null when they do not match.
/// Lower is better; the numbers are only used for ordering.
int? matchScore(String title, String query) {
  final t = normalizeSearchText(title);
  final q = normalizeSearchText(query);
  if (q.isEmpty || t.isEmpty) return null;
  if (t == q) return 0;
  if (t.startsWith(q)) return 1;
  final titleWords = t.split(' ');
  final queryWords = q.split(' ');
  // Whole query as one word inside the title ("piece" in "one piece").
  if (titleWords.contains(q)) return 2;
  // Every query word starts a word of the title, in any order.
  final used = <int>{};
  var allPrefixes = true;
  for (final qw in queryWords) {
    var found = false;
    for (var i = 0; i < titleWords.length; i++) {
      if (used.contains(i)) continue;
      if (titleWords[i].startsWith(qw)) {
        used.add(i);
        found = true;
        break;
      }
    }
    if (!found) {
      allPrefixes = false;
      break;
    }
  }
  if (allPrefixes) return 3;
  // Substring of the whole title, word order independent by definition.
  if (t.contains(q)) return 4;
  // Every query word appears somewhere inside the title.
  if (queryWords.every((qw) => titleWords.any((tw) => tw.contains(qw)))) {
    return 5;
  }
  // Typos, one query word at a time.
  final typoBudget = <int>{};
  var allTypos = true;
  for (final qw in queryWords) {
    var found = false;
    for (var i = 0; i < titleWords.length; i++) {
      if (typoBudget.contains(i)) continue;
      final tw = titleWords[i];
      final allowed = allowedTypos(qw.length);
      if (allowed == 0) continue;
      if (withinEditDistance(tw, qw, allowed)) {
        typoBudget.add(i);
        found = true;
        break;
      }
    }
    if (!found) {
      allTypos = false;
      break;
    }
  }
  if (allTypos) return 6;
  if (queryWords.length == 1 && trigramSimilarity(t, q) >= 0.45) return 7;
  return null;
}

/// Indexes of the whitespace-separated words of [title] that the query
/// matched, so the UI can bold them.
Set<int> matchedWordIndexes(String title, String query) {
  final q = normalizeSearchText(query);
  if (q.isEmpty) return const <int>{};
  final queryWords = q.split(' ');
  final words = title.split(RegExp(r'\s+'));
  final out = <int>{};
  for (var i = 0; i < words.length; i++) {
    final word = normalizeSearchText(words[i]);
    if (word.isEmpty) continue;
    for (final qw in queryWords) {
      if (qw.isEmpty) continue;
      if (word.startsWith(qw) ||
          word.contains(qw) ||
          withinEditDistance(word, qw, allowedTypos(qw.length))) {
        out.add(i);
        break;
      }
    }
  }
  return out;
}
