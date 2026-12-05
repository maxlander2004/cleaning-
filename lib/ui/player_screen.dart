import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/feature_flags.dart';
import '../core/models.dart';
import '../core/downloads/size_probe.dart';
import 'player_controls.dart';
import 'widgets.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.module,
    required this.item,
    required this.source,
    this.episode,
    this.episodes,
    this.episodeIndex,
  });

  final InstalledModule module;
  final MediaItem item;
  final StreamSource source;
  final Episode? episode;
  final List<Episode>? episodes;
  final int? episodeIndex;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  late final Player _player;
  late final VideoController _controller;
  late final AppState _state;
  Timer? _saveTimer;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  String? _errorDetails;
  bool _allowAutoRotate = false;
  final List<SubtitleTrack> _subtitleTracks = <SubtitleTrack>[];
  int _selectedSubtitle = -1;
  final List<AudioTrack> _audioTracks = <AudioTrack>[];
  int _selectedAudio = 0;

  late MediaItem _currentItem;
  late StreamSource _source;
  Episode? _currentEpisode;
  late int _currentEpisodeIndex;
  late List<Episode> _episodes;
  bool _locked = false;
  bool _autoplayNext = true;
  BoxFit _fit = BoxFit.contain;
  int _fitIndex = 0;
  final List<BoxFit> _fits = const [BoxFit.contain, BoxFit.cover, BoxFit.fill];

  String get _itemId => _currentEpisode == null
      ? _currentItem.id
      : '${_currentItem.id}:${_currentEpisode!.id}';

  String get _titleText => _currentEpisode == null
      ? _currentItem.title
      : '${_currentItem.title} · ${_currentEpisode!.label}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state = context.read<AppState>();
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 64 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    _controller = VideoController(_player);
    _currentItem = widget.item;
    _source = widget.source;
    _currentEpisode = widget.episode;
    _episodes = widget.episodes ?? const <Episode>[];
    _currentEpisodeIndex = widget.episodeIndex ?? 0;
    _player.stream.position.listen((v) {
      _position = v;
    });
    _player.stream.duration.listen((v) {
      _duration = v;
    });
    _player.stream.error.listen((m) {
      if (!mounted) return;
      setState(() {
        _error = _shortPlaybackError(m);
        _errorDetails = '${_source.url}\n\n$m';
      });
    });
    _player.stream.completed.listen((completed) {
      if (completed && mounted && _autoplayNext && _episodes.isNotEmpty) {
        final next = _currentEpisodeIndex + 1;
        if (next < _episodes.length) {
          unawaited(_switchEpisode(next));
        }
      }
    });
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );
    unawaited(_loadSetting());
    unawaited(_applyOrientation());
    unawaited(WakelockPlus.enable());
    unawaited(_open());
  }

  Future<void> _loadSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() => _allowAutoRotate = prefs.getBool('player_auto_rotate') ?? false);
      setState(() => _autoplayNext = prefs.getBool('player_autoplay_next') ?? true);
      await _applyOrientation();
    } catch (_) {}
  }

  Future<void> _applyOrientation() async {
    if (_allowAutoRotate) {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    } else {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  Future<void> _open() async {
    try {
      final resume = await _state.resumeFor(widget.module.moduleId, _itemId);
      final headers = mergedDownloadHeaders(_source.headers, _source.url);
      await _player.open(
        Media(
          _source.url,
          httpHeaders: headers,
          start: resume != null && resume > 5000
              ? Duration(milliseconds: resume)
              : null,
        ),
        play: true,
      );
      _subtitleTracks
        ..clear()
        ..addAll(_source.subtitles.map(SubtitleTrack.uri));
      _audioTracks
        ..clear()
        ..addAll(_player.state.tracks.audio);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _shortPlaybackError(error.toString());
        _errorDetails = '${_source.url}\n\n${error.toString()}';
      });
    }
  }

  Future<void> _switchEpisode(int newIndex) async {
    if (newIndex < 0 || newIndex >= _episodes.length) return;
    unawaited(_saveProgress());
    final state = _state;
    setState(() => _busy = true);
    try {
      final runtime = await state.runtimeFor(widget.module);
      final sources = await runtime.sources(_currentItem, episode: _episodes[newIndex]);
      if (!mounted || sources.isEmpty) {
        setState(() => _busy = false);
        return;
      }
      final chosen = sources.first;
      _source = chosen;
      final resume = await _state.resumeFor(
        widget.module.moduleId,
        '${_currentItem.id}:${_episodes[newIndex].id}',
      );
      await _player.open(
        Media(
          chosen.url,
          httpHeaders: mergedDownloadHeaders(chosen.headers, chosen.url),
          start: resume != null && resume > 5000
              ? Duration(milliseconds: resume)
              : null,
        ),
        play: true,
      );
      setState(() {
        _currentEpisode = _episodes[newIndex];
        _currentEpisodeIndex = newIndex;
        _busy = false;
      });
    } on Object {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _busy = false;

  Future<void> _saveProgress() async {
    if (!mounted) return;
    if (_position.inMilliseconds < 5000) return;
    await _state.saveProgress(
      widget.module.moduleId,
      _currentItem.id,
      _position.inMilliseconds,
      _duration.inMilliseconds,
      episodeId: _currentEpisode?.id,
      title: _currentEpisode == null
          ? _currentItem.title
          : '${_currentItem.title} - ${_currentEpisode!.title}',
      subtitle: _currentEpisode?.label,
      poster: _currentItem.poster,
      payload: jsonEncode(_currentItem.toJson()),
      season: _currentEpisode?.season,
      episodeNumber: _currentEpisode?.number,
      lastQuality: widget.source.quality,
      completed: _duration.inMilliseconds > 0 &&
          _position.inMilliseconds >= (_duration.inMilliseconds * 0.95).round(),
    );
  }

  Future<void> _refreshSource() async {
    try {
      final runtime = await _state.runtimeFor(widget.module);
      final sources = await runtime.sources(_currentItem, episode: _currentEpisode);
      if (sources.isEmpty) return;
      final currentQuality = _source.quality;
      StreamSource chosen = sources.first;
      for (final s in sources) {
        if (s.quality == currentQuality) {
          chosen = s;
          break;
        }
      }
      if (mounted) setState(() => _source = chosen);
    } on Object {
      // Keep the current source; playback will surface the original error.
    }
  }

  String _shortPlaybackError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('403')) {
      return 'The server refused this stream (403).';
    }
    if (lower.contains('401')) {
      return 'The server requires authentication (401).';
    }
    if (lower.contains('404') || lower.contains('410')) {
      return 'This stream link expired. Try another source.';
    }
    if (lower.contains('timeout')) {
      return 'The stream timed out. Try again.';
    }
    if (raw.trim().isEmpty) {
      return 'Playback failed. Tap View details for the full error.';
    }
    final firstLine = raw.split('\n').first.trim();
    return firstLine.length > 120
        ? '${firstLine.substring(0, 120)}…'
        : firstLine;
  }

  Future<void> _download() async {
    if (!await _state.ensureDownloadLocation(context)) return;
    if (!mounted) return;
    try {
      await _state.queueDownload(
        moduleId: widget.module.moduleId,
        itemId: _itemId,
        title: _currentEpisode == null
            ? _currentItem.title
            : '${_currentItem.title} - ${_currentEpisode!.title}',
        source: _source,
        poster: _currentItem.poster,
        payload: jsonEncode(_currentItem.toJson()),
      );
      if (!mounted) return;
      showSnack(context, 'Queued for download.');
    } on Object catch (error) {
      if (!mounted) return;
      showSnack(context, error.toString());
    }
  }

  void _skipIntro() {
    final pos = _position + const Duration(seconds: 85);
    unawaited(_player.seek(pos));
  }

  Future<void> _setAutoplay(bool value) async {
    setState(() => _autoplayNext = value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('player_autoplay_next', value);
    } catch (_) {}
  }

  Future<void> _restoreSystemUi() async {
    await SystemChrome.setPreferredOrientations(const []);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    unawaited(_saveProgress());
    _player.dispose();
    unawaited(WakelockPlus.disable());
    unawaited(_restoreSystemUi());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!kNewPlayerScreen) {
      return _buildLegacy();
    }
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_restoreSystemUi());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: Video(
                controller: _controller,
                fit: _fit,
                controls: (vs) => SynthetiqControls(
                  videoState: vs,
                  player: _player,
                  title: _currentItem.title,
                  episodeLabel: _currentEpisode?.label,
                  onBack: () => Navigator.of(context).maybePop(),
                  onDownload: _download,
                  episodes: _episodes,
                  episodeIndex: _currentEpisodeIndex,
                  onEpisodeChange: (i) => unawaited(_switchEpisode(i)),
                  subtitleTracks: _subtitleTracks,
                  selectedSubtitle: _selectedSubtitle,
                  onSubtitleSelect: (i) {
                    setState(() => _selectedSubtitle = i);
                    if (i < 0) {
                      _player.setSubtitleTrack(SubtitleTrack.no());
                    } else if (i < _subtitleTracks.length) {
                      _player.setSubtitleTrack(_subtitleTracks[i]);
                    }
                  },
                  audioTracks: _audioTracks,
                  selectedAudio: _selectedAudio,
                  onAudioSelect: (i) {
                    setState(() => _selectedAudio = i);
                    if (i < _audioTracks.length) {
                      _player.setAudioTrack(_audioTracks[i]);
                    }
                  },
                  locked: _locked,
                  onLockChanged: (v) => setState(() => _locked = v),
                  onAspectRatioTap: () {
                    setState(() {
                      _fitIndex = (_fitIndex + 1) % _fits.length;
                      _fit = _fits[_fitIndex];
                    });
                  },
                  onSubtitleTap: () {},
                  onSkipIntro: _skipIntro,
                  autoplayNext: _autoplayNext,
                  onAutoplayChanged: (v) => unawaited(_setAutoplay(v)),
                ),
              ),
            ),
            if (_error != null)
              Positioned.fill(
                child: Center(
                  child: Card(
                    color: const Color(0xFF1A1B22),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, style: const TextStyle(color: Colors.redAccent), textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 4,
                            children: [
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    _error = null;
                                    _errorDetails = null;
                                  });
                                  unawaited(_refreshSource());
                                  unawaited(_open());
                                },
                                child: const Text('Retry'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.of(context).maybePop(),
                                child: const Text('Try another source'),
                              ),
                              TextButton(
                                onPressed: () {
                                  showModalBottomSheet<void>(
                                    context: context,
                                    showDragHandle: true,
                                    isScrollControlled: true,
                                    builder: (context) => SafeArea(
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            const Text(
                                              'Playback details',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            SelectableText(
                                              _errorDetails ?? _source.url,
                                              style: const TextStyle(
                                                fontFamily: 'monospace',
                                                fontSize: 11,
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            FilledButton.icon(
                                              onPressed: () {
                                                Clipboard.setData(
                                                  ClipboardData(
                                                    text: _errorDetails ?? _source.url,
                                                  ),
                                                );
                                                Navigator.of(context).pop();
                                              },
                                              icon: const Icon(Icons.copy),
                                              label: const Text('Copy'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                child: const Text('View details'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_busy)
              const Positioned.fill(
                child: ColoredBox(
                  color: Colors.black54,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegacy() {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(_titleText, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Download', icon: const Icon(Icons.download_outlined), onPressed: _download),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: Video(controller: _controller, controls: MaterialVideoControls)),
          if (_error != null)
            Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12))),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Text(_format(_position), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: LinearProgressIndicator(
                      value: _duration.inMilliseconds <= 0 ? 0 : (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0),
                      minHeight: 2,
                    ),
                  ),
                ),
                Text(_format(_duration), style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _format(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
}
