import '../db/app_database.dart';
import 'search_text.dart';
import 'tmdb_suggestions.dart';

/// Where a suggestion came from, which decides its icon and rank.
enum SuggestionKind { history, local, tmdb }

/// A title already seen in the app: library, continue watching, downloads or
/// earlier search results. These work with no network.
class SeenTitle {
  const SeenTitle({required this.title, this.year, this.poster, this.pluginId});

  final String title;
  final String? year;
  final String? poster;
  final String? pluginId;
}

class SearchSuggestion {
  const SearchSuggestion({
    required this.title,
    required this.kind,
    this.year,
    this.poster,
    this.typeLabel,
    this.pluginId,
  });

  final String title;
  final SuggestionKind kind;
  final String? year;
  final String? poster;

  /// "Movie" / "TV" for TMDB hits.
  final String? typeLabel;
  final String? pluginId;

  /// What tapping the row should search for: the known full title.
  String get query => title;
}

/// Merges history, local titles and TMDB hits into one ranked list.
///
/// Order: matching history (prefix matches first), local titles, TMDB. Rows
/// are de-duplicated by normalized title so the same film never appears twice.
List<SearchSuggestion> buildSuggestions({
  required String query,
  required List<SearchHistoryEntry> history,
  required List<SeenTitle> local,
  required List<TmdbSuggestion> tmdb,
  int limit = 8,
}) {
  final q = normalizeSearchText(query);
  if (q.isEmpty) return const <SearchSuggestion>[];

  final out = <SearchSuggestion>[];
  final seen = <String>{};

  bool add(SearchSuggestion suggestion) {
    final key = normalizeSearchText(suggestion.title);
    if (key.isEmpty) return false;
    if (!seen.add(key)) return false;
    out.add(suggestion);
    return out.length < limit;
  }

  final rankedHistory = <({int score, int prefix, SearchHistoryEntry entry})>[];
  for (final entry in history) {
    final score = matchScore(entry.query, query);
    if (score == null) continue;
    final prefix = entry.normalized.startsWith(q) ? 0 : 1;
    rankedHistory.add((score: score, prefix: prefix, entry: entry));
  }
  rankedHistory.sort((a, b) {
    if (a.prefix != b.prefix) return a.prefix.compareTo(b.prefix);
    if (a.score != b.score) return a.score.compareTo(b.score);
    return b.entry.searchedAt.compareTo(a.entry.searchedAt);
  });
  for (final row in rankedHistory) {
    if (!add(SearchSuggestion(
      title: row.entry.query,
      kind: SuggestionKind.history,
    ))) {
      return out;
    }
  }

  final rankedLocal = <({int score, SeenTitle title})>[];
  for (final title in local) {
    final score = matchScore(title.title, query);
    if (score == null) continue;
    rankedLocal.add((score: score, title: title));
  }
  rankedLocal.sort((a, b) => a.score.compareTo(b.score));
  for (final row in rankedLocal) {
    if (!add(SearchSuggestion(
      title: row.title.title,
      kind: SuggestionKind.local,
      year: row.title.year,
      poster: row.title.poster,
      pluginId: row.title.pluginId,
    ))) {
      return out;
    }
  }

  // TMDB is already relevance-ranked; keep its order and only use the matcher
  // to sort exact-ish hits ahead of translations that do not normalize.
  final scored = <({int score, int index, TmdbSuggestion item})>[];
  for (var i = 0; i < tmdb.length; i++) {
    final item = tmdb[i];
    scored.add((score: matchScore(item.text, query) ?? 100, index: i, item: item));
  }
  scored.sort((a, b) {
    if (a.score != b.score) return a.score.compareTo(b.score);
    return a.index.compareTo(b.index);
  });
  for (final row in scored) {
    if (!add(SearchSuggestion(
      title: row.item.text,
      kind: SuggestionKind.tmdb,
      year: row.item.year,
      poster: row.item.posterUrl,
      typeLabel: row.item.mediaType == 'tv' ? 'TV' : 'Movie',
    ))) {
      return out;
    }
  }
  return out;
}
