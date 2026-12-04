import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

/// A single TMDB suggestion.
class TmdbSuggestion {
  const TmdbSuggestion({required this.text, required this.mediaType});

  final String text;
  final String mediaType; // movie | tv
}

class TmdbSuggestionService {
  TmdbSuggestionService({required this.apiKey, Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
            ));

  final String apiKey;
  final Dio _dio;

  // Simple in-memory 24h cache.
  final Map<String, ({List<TmdbSuggestion> items, DateTime time})> _cache =
      <String, ({List<TmdbSuggestion> items, DateTime time})>{};

  Timer? _debounce;
  CancelToken? _activeToken;

  void cancel() {
    _debounce?.cancel();
    _activeToken?.cancel();
  }

  /// Schedules a debounced fetch. [onResult] receives the final list (or empty on failure).
  void schedule(String query, void Function(List<TmdbSuggestion>) onResult) {
    _debounce?.cancel();
    _activeToken?.cancel();
    final q = query.trim();
    if (q.length < 2) {
      onResult(const <TmdbSuggestion>[]);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final token = CancelToken();
      _activeToken = token;
      try {
        final cached = _cache[q];
        if (cached != null &&
            DateTime.now().difference(cached.time) < const Duration(hours: 24)) {
          if (!token.isCancelled) onResult(cached.items);
          return;
        }
        final response = await _dio.get<Map<String, dynamic>>(
          'https://api.themoviedb.org/3/search/multi',
          queryParameters: <String, dynamic>{
            'api_key': apiKey,
            'query': q,
            'include_adult': false,
          },
          cancelToken: token,
          options: Options(validateStatus: (s) => s != null && s < 500),
        );
        if (token.isCancelled) return;
        final results = response.data?['results'];
        final out = <TmdbSuggestion>[];
        final seen = <String>{};
        if (results is List) {
          for (final r in results) {
            if (r is! Map) continue;
            final mt = (r['media_type'] ?? '').toString();
            if (mt != 'movie' && mt != 'tv') continue;
            final title = (r['title'] ?? r['name'] ?? '').toString().trim();
            if (title.isEmpty) continue;
            if (!seen.add(title.toLowerCase())) continue;
            out.add(TmdbSuggestion(text: title, mediaType: mt));
            if (out.length >= 10) break;
          }
        }
        _cache[q] = (items: out, time: DateTime.now());
        if (!token.isCancelled) onResult(out);
      } on Object {
        // Fail silently.
        if (!token.isCancelled) onResult(const <TmdbSuggestion>[]);
      }
    });
  }
}
