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
import 'widgets.dart';

const Color _accent = Color(0xFF2979FF);

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.module,
    required this.item,
    required this.source,
    this.episode,
  });

  final InstalledModule module;
  final MediaItem item;
  final StreamSource source;
  final Episode? episode;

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
  bool _allowAutoRotate = false;
  final List<SubtitleTrack> _subtitleTracks = <SubtitleTrack>[];
  int _selectedSubtitle = -1; // -1 = off

  String get _itemId => widget.episode == null
      ? widget.item.id
      : '${widget.item.id}:${widget.episode!.id}';

  String get _titleText => widget.episode == null
      ? widget.item.title
      : '${widget.item.title} · ${widget.episode!.label}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state = context.read<AppState>();
    _player = Player();
    _controller = VideoController(_player);
    // Position/duration are plain fields now; no setState on every tick.
    _player.stream.position.listen((v) {
      _position = v;
    });
    _player.stream.duration.listen((v) {
      _duration = v;
    });
    _player.stream.error.listen((m) {
      if (mounted) setState(() => _error = m);
    });
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );
    unawaited(_loadSetting());
    unawaited(_applyOrientation());
    unawaited(WakelockPlus.enable());
    if (kNewPlayerScreen) {
      unawaited(_open());
    } else {
      _player.stream.position.listen((value) {
        if (mounted) setState(() => _position = value);
      });
      _player.stream.duration.listen((value) {
        if (mounted) setState(() => _duration = value);
      });
      unawaited(_open());
    }
  }

  Future<void> _loadSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() => _allowAutoRotate = prefs.getBool('player_auto_rotate') ?? false);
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
      await _player.open(
        Media(widget.source.url, httpHeaders: widget.source.headers),
        play: true,
      );
      // Load external subtitles.
      _subtitleTracks.clear();
      for (final url in widget.source.subtitles) {
        _subtitleTracks.add(SubtitleTrack.uri(url));
      }
      final resume =
          await _state.resumeFor(widget.module.moduleId, _itemId);
      if (resume != null && resume > 5000) {
        await _player.seek(Duration(milliseconds: resume));
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  Future<void> _saveProgress() async {
    if (!mounted) return;
    if (_position.inMilliseconds < 5000) return;
    await _state.saveProgress(
      widget.module.moduleId,
      widget.item.id,
      _position.inMilliseconds,
      _duration.inMilliseconds,
      episodeId: widget.episode?.id,
      title: widget.episode == null
          ? widget.item.title
          : '${widget.item.title} - ${widget.episode!.title}',
      subtitle: widget.episode?.label,
      poster: widget.item.poster,
      payload: jsonEncode(widget.item.toJson()),
      season: widget.episode?.season,
      episodeNumber: widget.episode?.number,
      lastQuality: widget.source.quality,
      completed: _duration.inMilliseconds > 0 &&
          _position.inMilliseconds >= (_duration.inMilliseconds * 0.95).round(),
    );
  }

  Future<void> _download() async {
    if (!await _state.ensureDownloadLocation(context)) return;
    if (!mounted) return;
    try {
      await _state.queueDownload(
        moduleId: widget.module.moduleId,
        itemId: _itemId,
        title: widget.episode == null
            ? widget.item.title
            : '${widget.item.title} - ${widget.episode!.title}',
        source: widget.source,
        poster: widget.item.poster,
      );
      if (!mounted) return;
      showSnack(context, 'Queued for download.');
    } on Object catch (error) {
      if (!mounted) return;
      showSnack(context, error.toString());
    }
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

  Future<void> _applySubtitle(int index) async {
    setState(() => _selectedSubtitle = index);
    if (index < 0) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
    } else if (index < _subtitleTracks.length) {
      await _player.setSubtitleTrack(_subtitleTracks[index]);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kNewPlayerScreen) {
      return _buildLegacy();
    }
    final data = MaterialVideoControlsThemeData(
      volumeGesture: true,
      brightnessGesture: true,
      seekGesture: true,
      seekOnDoubleTap: true,
      seekOnDoubleTapLayoutTapsRatios: const [2, 1, 2],
      speedUpOnLongPress: true,
      speedUpFactor: 2.0,
      controlsHoverDuration: const Duration(seconds: 3),
      visibleOnMount: true,
      seekBarPositionColor: _accent,
      seekBarThumbColor: _accent,
      topButtonBar: [
        MaterialCustomButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              _titleText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
        ),
        MaterialCustomButton(
          icon: const Icon(Icons.download_outlined),
          onPressed: _download,
        ),
      ],
      bottomButtonBar: [
        const MaterialPositionIndicator(),
        const Spacer(),
        // Aspect ratio button (Fit/Fill/Zoom) replaces fullscreen button.
        MaterialCustomButton(
          icon: const Icon(Icons.aspect_ratio),
          onPressed: () {},
        ),
        MaterialCustomButton(
          icon: const Icon(Icons.subtitles_outlined),
          onPressed: () => _showSubtitleSheet(context),
        ),
      ],
      primaryButtonBar: [
        const Spacer(flex: 2),
        MaterialCustomButton(
          icon: const Icon(Icons.replay_10),
          onPressed: () => _player.seek(
            _position - const Duration(seconds: 10),
          ),
        ),
        const Spacer(),
        const MaterialPlayOrPauseButton(iconSize: 48.0),
        const Spacer(),
        MaterialCustomButton(
          icon: const Icon(Icons.forward_10),
          onPressed: () => _player.seek(
            _position + const Duration(seconds: 10),
          ),
        ),
        const Spacer(flex: 2),
      ],
    );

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
              child: MaterialVideoControlsTheme(
                normal: data,
                fullscreen: data,
                child: Video(
                  controller: _controller,
                  fit: BoxFit.contain,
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
                          Text(
                            _error!,
                            style: const TextStyle(color: Colors.redAccent),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () {
                                  setState(() => _error = null);
                                  unawaited(_open());
                                },
                                child: const Text('Retry'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.of(context).maybePop(),
                                child: const Text('Try another source'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showSubtitleSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Off'),
              trailing: _selectedSubtitle == -1 ? const Icon(Icons.check) : null,
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_applySubtitle(-1));
              },
            ),
            for (var i = 0; i < _subtitleTracks.length; i++)
              ListTile(
                title: Text('Track ${i + 1}'),
                trailing: _selectedSubtitle == i ? const Icon(Icons.check) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_applySubtitle(i));
                },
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
          IconButton(
            tooltip: 'Download',
            icon: const Icon(Icons.download_outlined),
            onPressed: _download,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Video(controller: _controller, controls: MaterialVideoControls),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Text(_format(_position), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: LinearProgressIndicator(
                      value: _duration.inMilliseconds <= 0
                          ? 0
                          : (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0),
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
