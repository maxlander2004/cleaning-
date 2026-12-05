import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import 'widgets.dart';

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

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  late final AppState _state;
  Timer? _saveTimer;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;

  String get _itemId => widget.episode == null
      ? widget.item.id
      : '${widget.item.id}:${widget.episode!.id}';

  @override
  void initState() {
    super.initState();
    // Read once, in initState, so nothing below touches BuildContext across an
    // await.
    _state = context.read<AppState>();
    _player = Player();
    _controller = VideoController(_player);
    _player.stream.position.listen((value) {
      if (mounted) setState(() => _position = value);
    });
    _player.stream.duration.listen((value) {
      if (mounted) setState(() => _duration = value);
    });
    _player.stream.error.listen((message) {
      if (mounted) setState(() => _error = message);
    });
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await _player.open(
        Media(widget.source.url, httpHeaders: widget.source.headers),
        play: true,
      );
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

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_saveProgress());
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(
          widget.episode == null
              ? widget.item.title
              : '${widget.item.title} · ${widget.episode!.label}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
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
            child: Video(
              controller: _controller,
              controls: MaterialVideoControls,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Text(
                  _format(_position),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: LinearProgressIndicator(
                      value: _duration.inMilliseconds <= 0
                          ? 0
                          : (_position.inMilliseconds /
                                  _duration.inMilliseconds)
                              .clamp(0.0, 1.0),
                      minHeight: 2,
                    ),
                  ),
                ),
                Text(
                  _format(_duration),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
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
