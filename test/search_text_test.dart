import 'package:flutter_test/flutter_test.dart';
import 'package:vesper_player/core/db/app_database.dart';
import 'package:vesper_player/core/search/search_text.dart';
import 'package:vesper_player/core/search/suggestions.dart';
import 'package:vesper_player/core/search/tmdb_suggestions.dart';

SearchHistoryEntry historyRow(String query, {int minutesAgo = 0, int uses = 1}) =>
    SearchHistoryEntry(
      query: query,
      normalized: normalizeSearchText(query),
      searchedAt: DateTime(2026, 12, 6).subtract(Duration(minutes: minutesAgo)),
      useCount: uses,
    );

void main() {
  group('normalizeSearchText', () {
    test('folds case, accents and punctuation', () {
      expect(normalizeSearchText('  Amélie!  '), 'amelie');
      expect(normalizeSearchText('Spider-Man: No Way Home'),
          'spider man no way home');
    });

    test('drops a leading article only from multi-word titles', () {
      expect(normalizeSearchText('The Matrix'), 'matrix');
      expect(normalizeSearchText('A Quiet Place'), 'quiet place');
      expect(normalizeSearchText('A'), 'a');
      expect(normalizeSearchText('An'), 'an');
    });
  });

  group('matchScore', () {
    test('prefix and word-prefix matches', () {
      expect(matchScore('One Piece', 'one'), isNotNull);
      expect(matchScore('One Piece', 'pie'), isNotNull);
      expect(matchScore('One Piece', 'piece one'), isNotNull);
    });

    test('partial names still match', () {
      expect(matchScore('Avatar: The Way of Water', 'av'), isNotNull);
      expect(matchScore('The Avengers', 'av'), isNotNull);
      expect(matchScore('Avengers: Endgame', 'av'), isNotNull);
    });

    test('typo tolerance: 1 for 4-8 characters, 2 above', () {
      expect(matchScore('Naruto', 'narto'), isNotNull);
      expect(matchScore('Naruto Shippuden', 'nartuo'), isNotNull);
      expect(matchScore('Interstellar', 'intersteller'), isNotNull);
    });

    test('unrelated text does not match', () {
      expect(matchScore('Breaking Bad', 'zzzz'), isNull);
      expect(matchScore('One Piece', 'xyz'), isNull);
    });
  });

  group('suggestions', () {
    final history = [
      historyRow('One Piece', minutesAgo: 5),
      historyRow('Piece of Cake', minutesAgo: 1),
      historyRow('Naruto', minutesAgo: 10),
    ];

    test('history prefix matches come before the rest', () {
      final out = buildSuggestions(
        query: 'pie',
        history: history,
        local: const [],
        tmdb: const [],
      );
      expect(out.first.title, 'Piece of Cake');
      expect(out.map((e) => e.title), contains('One Piece'));
    });

    test('orders history, then local, then TMDB and de-duplicates', () {
      final out = buildSuggestions(
        query: 'pie',
        history: [historyRow('One Piece', minutesAgo: 1)],
        local: const [SeenTitle(title: 'One Piece Film Red')],
        tmdb: const [
          TmdbSuggestion(text: 'One Piece', mediaType: 'tv'),
          TmdbSuggestion(text: 'Piece by Piece', mediaType: 'movie'),
        ],
      );
      expect(out.map((e) => e.title), [
        'One Piece',
        'One Piece Film Red',
        'Piece by Piece',
      ]);
      expect(out.first.kind, SuggestionKind.history);
      expect(out[1].kind, SuggestionKind.local);
      expect(out[2].kind, SuggestionKind.tmdb);
    });

    test('caps the list at the limit', () {
      final out = buildSuggestions(
        query: 'a',
        history: [
          for (var i = 0; i < 20; i++) historyRow('Avatar $i', minutesAgo: i),
        ],
        local: const [],
        tmdb: const [],
      );
      expect(out.length, 8);
    });
  });
}
