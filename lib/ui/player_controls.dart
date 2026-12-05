import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../core/models.dart';

const Color _accent = Color(0xFF2979FF);

class PlayerGestureConfig {
  const PlayerGestureConfig._();
  static const double doubleTapZoneLeft = 0.4;
  static const double doubleTapZoneRight = 0.4;
  static const Duration doubleTapWindow = Duration(milliseconds: 600);
  static const Duration holdToSpeedDelay = Duration(milliseconds: 500);
  static const Duration controlsAutoHide = Duration(seconds: 3);
  static const Duration sideBarFade = Duration(milliseconds: 1500);
  static const double minSpeed = 0.25;
  static const double maxSpeed = 4.0;
  static const double speedStep = 0.25;
  static const int seekSeconds = 10;
  static const double minZoom = 0.95;
  static const double maxZoom = 4.0;
}

class SynthetiqControls extends StatefulWidget {
  const SynthetiqControls({
    super.key,
    required this.videoState,
    required this.player,
    required this.title,
    required this.episodeLabel,
    required this.onBack,
    required this.onDownload,
    required this.episodes,
    required this.episodeIndex,
    required this.onEpisodeChange,
    required this.subtitleTracks,
    required this.selectedSubtitle,
    required this.onSubtitleSelect,
    required this.audioTracks,
    required this.selectedAudio,
    required this.onAudioSelect,
    required this.locked,
    required this.onLockChanged,
    required this.onAspectRatioTap,
    required this.onSubtitleTap,
    required this.onSkipIntro,
    required this.onPip,
    required this.onPinchUpdate,
    required this.autoplayNext,
    required this.onAutoplayChanged,
    this.zoom = 1.0,
    this.pan = Offset.zero,
  });

  final VideoState videoState;
  final Player player;
  final String title;
  final String? episodeLabel;
  final VoidCallback onBack;
  final VoidCallback onDownload;
  final List<Episode> episodes;
  final int episodeIndex;
  final ValueChanged<int> onEpisodeChange;
  final List<SubtitleTrack> subtitleTracks;
  final int selectedSubtitle;
  final ValueChanged<int> onSubtitleSelect;
  final List<AudioTrack> audioTracks;
  final int selectedAudio;
  final ValueChanged<int> onAudioSelect;
  final bool locked;
  final ValueChanged<bool> onLockChanged;
  final VoidCallback onAspectRatioTap;
  final VoidCallback onSubtitleTap;
  final VoidCallback onSkipIntro;
  final VoidCallback onPip;
  final void Function(double scale, Offset pan) onPinchUpdate;
  final bool autoplayNext;
  final ValueChanged<bool> onAutoplayChanged;
  final double zoom;
  final Offset pan;

  @override
  State<SynthetiqControls> createState() => _SynthetiqControlsState();
}

class _SynthetiqControlsState extends State<SynthetiqControls> {
  bool _visible = true;
  Timer? _hideTimer;
  bool _locked = false;
  double _speed = 1.0;
  double _prevSpeed = 1.0;
  bool _holding = false;
  Timer? _holdTimer;
  Timer? _tapTimer;
  int _doubleTapCount = 0;
  Timer? _doubleTapTimer;
  String? _doubleTapLabel;
  bool _scrubbing = false;
  Duration _scrubPosition = Duration.zero;
  double _volume = 1.0;
  double _brightness = 0.5;
  bool _showSideBar = false;
  Timer? _sideBarTimer;
  double _zoom = 1.0;
  Offset _pan = Offset.zero;
  double _baseZoom = 1.0;
  Offset _basePan = Offset.zero;
  Offset _baseFocal = Offset.zero;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    _locked = widget.locked;
    _startHideTimer();
    widget.player.stream.completed.listen((completed) {
      if (completed && mounted && widget.episodes.isNotEmpty) {
        final next = widget.episodeIndex + 1;
        if (next < widget.episodes.length) {
          widget.onEpisodeChange(next);
        }
      }
    });
  }

  void _startHideTimer() {
    _hideTimer?.cancel();
    if (_scrubbing || _sheetOpen) return;
    _hideTimer = Timer(PlayerGestureConfig.controlsAutoHide, () {
      if (mounted && !_scrubbing && !_sheetOpen) setState(() => _visible = false);
    });
  }

  void _showControls() {
    if (_locked) return;
    setState(() => _visible = true);
    _startHideTimer();
  }

  void _toggleControls() {
    if (_locked) return;
    setState(() => _visible = !_visible);
    if (_visible) _startHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _holdTimer?.cancel();
    _doubleTapTimer?.cancel();
    _sideBarTimer?.cancel();
    super.dispose();
  }

  void _onTapDown(TapDownDetails d) {
    if (_locked) return;
    _tapTimer?.cancel();
    _tapTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _toggleControls();
    });
  }

  void _onDoubleTap(TapDownDetails details, Size size) {
    _tapTimer?.cancel();
    if (_locked) return;
    final x = details.localPosition.dx;
    final leftZone = size.width * PlayerGestureConfig.doubleTapZoneLeft;
    final rightStart = size.width * (1 - PlayerGestureConfig.doubleTapZoneRight);
    if (x < leftZone) {
      _stackedSeek(-PlayerGestureConfig.seekSeconds);
    } else if (x > rightStart) {
      _stackedSeek(PlayerGestureConfig.seekSeconds);
    } else {
      if (widget.player.state.playing) {
        widget.player.pause();
      } else {
        widget.player.play();
      }
      setState(() {});
    }
  }

  void _stackedSeek(int delta) {
    _doubleTapCount++;
    final total = delta * _doubleTapCount;
    setState(() => _doubleTapLabel = '${total >= 0 ? '+' : ''}${total}s');
    _doubleTapTimer?.cancel();
    _doubleTapTimer = Timer(PlayerGestureConfig.doubleTapWindow, () {
      final pos = widget.player.state.position + Duration(seconds: total);
      widget.player.seek(pos);
      if (mounted) setState(() => _doubleTapLabel = null);
      _doubleTapCount = 0;
    });
  }

  void _onLongPressStart(LongPressStartDetails d) {
    if (_locked || !widget.player.state.playing) return;
    _holdTimer = Timer(PlayerGestureConfig.holdToSpeedDelay, () {
      _prevSpeed = _speed;
      _holding = true;
      widget.player.setRate(2.0);
      if (mounted) setState(() => _speed = 2.0);
    });
  }

  void _onLongPressMove(LongPressMoveUpdateDetails d) {
    if (!_holding) return;
    // slide right/up faster, left/down slower
    final delta = (d.offsetFromOrigin.dx - d.offsetFromOrigin.dy) / 200.0;
    var newSpeed = (_prevSpeed + delta * 0.25).clamp(PlayerGestureConfig.minSpeed, PlayerGestureConfig.maxSpeed);
    // snap to 0.25 steps
    newSpeed = (newSpeed / 0.25).round() * 0.25;
    if (newSpeed != _speed) {
      _speed = newSpeed;
      widget.player.setRate(_speed);
      HapticFeedback.lightImpact();
      if (mounted) setState(() {});
    }
  }

  void _onLongPressEnd(LongPressEndDetails d) {
    _holdTimer?.cancel();
    if (_holding) {
      _holding = false;
      _speed = _prevSpeed;
      widget.player.setRate(_speed);
      if (mounted) setState(() {});
    }
  }

  void _onVerticalDrag(DragUpdateDetails d, bool left) {
    if (_locked) return;
    if (left) {
      _brightness = (_brightness - d.delta.dy / 300.0).clamp(0.0, 1.0);
      try {
        ScreenBrightness().setScreenBrightness(_brightness);
      } catch (_) {}
    } else {
      _volume = (_volume - d.delta.dy / 300.0).clamp(0.0, 2.0);
      widget.player.setVolume(_volume * 100.0);
    }
    setState(() => _showSideBar = true);
    _sideBarTimer?.cancel();
    _sideBarTimer = Timer(PlayerGestureConfig.sideBarFade, () {
      if (mounted) setState(() => _showSideBar = false);
    });
  }

  void _onHorizontalDragStart(DragStartDetails d) {
    if (_locked) return;
    _scrubbing = true;
    _scrubPosition = widget.player.state.position;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails d, Size size) {
    if (_locked || !_scrubbing) return;
    final deltaSeconds = (d.delta.dx / size.width) * 60;
    final newPos = _scrubPosition + Duration(seconds: deltaSeconds.round());
    setState(() => _scrubPosition = newPos);
  }

  void _onHorizontalDragEnd(DragEndDetails d) {
    if (_locked) return;
    final diff = (_scrubPosition - widget.player.state.position).inSeconds.abs();
    if (diff >= 7) {
      widget.player.seek(_scrubPosition);
    }
    setState(() => _scrubbing = false);
    _startHideTimer();
  }

  Future<void> _openSpeedSheet() async {
    _sheetOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => _SpeedSheet(
        current: _speed,
        onPick: (v) {
          _speed = v;
          _prevSpeed = v;
          widget.player.setRate(v);
          setState(() {});
        },
      ),
    );
    _sheetOpen = false;
    _startHideTimer();
  }

  Future<void> _openAudioSheet() async {
    _sheetOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.audioTracks.length; i++)
              ListTile(
                title: Text(widget.audioTracks[i].title ?? 'Track ${i + 1}'),
                trailing: widget.selectedAudio == i ? const Icon(Icons.check) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  widget.onAudioSelect(i);
                },
              ),
            if (widget.audioTracks.isEmpty)
              const ListTile(title: Text('No audio tracks')),
          ],
        ),
      ),
    );
    _sheetOpen = false;
    _startHideTimer();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _onTapDown,
      onDoubleTapDown: (d) => _onDoubleTap(d, size),
      onLongPressStart: _onLongPressStart,
      onLongPressMoveUpdate: _onLongPressMove,
      onLongPressEnd: _onLongPressEnd,
      onVerticalDragUpdate: (d) {
        final left = d.localPosition.dx < size.width / 2;
        _onVerticalDrag(d, left);
      },
      onHorizontalDragStart: _onHorizontalDragStart,
      onHorizontalDragUpdate: (d) => _onHorizontalDragUpdate(d, size),
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onScaleStart: (d) {
        _baseZoom = _zoom;
        _basePan = _pan;
        _baseFocal = d.focalPoint;
      },
      onScaleUpdate: (d) {
        if (d.pointerCount < 2) return;
        final newZoom = (_baseZoom * d.scale).clamp(0.95, 4.0);
        final snapped = (newZoom - 1.0).abs() < 0.05 ? 1.0 : newZoom;
        final newPan = _basePan + (d.focalPoint - _baseFocal);
        _zoom = snapped;
        _pan = newPan;
        widget.onPinchUpdate(snapped, newPan);
      },
      onScaleEnd: (_) {},
      child: Stack(
        children: [
          // video rendered by Video widget behind; this overlay on top
          if (_doubleTapLabel != null)
            Center(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  _doubleTapLabel!,
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
              ),
            ),
          if (_showSideBar)
            Positioned(
              left: 24,
              top: size.height * 0.3,
              child: _sideBar(_volume, _brightness),
            ),
          if (_scrubbing)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${_format(_scrubPosition)}  [${_signed(_scrubPosition.inSeconds - widget.player.state.position.inSeconds)}]',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
          if (_holding)
            Positioned(
              top: 24,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_speed.toStringAsFixed(2)}x >>',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
          if (_visible && !_locked)
            _buildControls(context),
          if (_locked)
            Positioned(
              left: 12,
              top: size.height / 2 - 24,
              child: IconButton(
                icon: const Icon(Icons.lock, color: Colors.white),
                onPressed: () {
                  widget.onLockChanged(false);
                  setState(() => _locked = false);
                  _showControls();
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _sideBar(double vol, double bri) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          const Icon(Icons.volume_up, color: Colors.white, size: 18),
          Text(vol.toStringAsFixed(1), style: const TextStyle(color: Colors.white, fontSize: 11)),
          const SizedBox(height: 8),
          const Icon(Icons.brightness_6, color: Colors.white, size: 18),
          Text(bri.toStringAsFixed(1), style: const TextStyle(color: Colors.white, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _buildControls(BuildContext context) {
    return Column(
      children: [
        // top bar
        Container(
          color: Colors.black38,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: widget.onBack),
              Expanded(
                child: Text(
                  widget.episodeLabel == null
                      ? widget.title
                      : '${widget.title} · ${widget.episodeLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              IconButton(icon: const Icon(Icons.download_outlined, color: Colors.white), onPressed: widget.onDownload),
              IconButton(
                icon: Icon(
                  widget.autoplayNext ? Icons.playlist_play : Icons.playlist_remove,
                  color: Colors.white,
                ),
                tooltip: 'Auto-play next',
                onPressed: () => widget.onAutoplayChanged(!widget.autoplayNext),
              ),
              IconButton(
                icon: const Icon(Icons.picture_in_picture_alt, color: Colors.white),
                onPressed: widget.onPip,
              ),
              IconButton(
                icon: const Icon(Icons.lock_outline, color: Colors.white),
                onPressed: () {
                  widget.onLockChanged(true);
                  setState(() => _locked = true);
                  setState(() => _visible = false);
                },
              ),
            ],
          ),
        ),
        const Spacer(),
        // center
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.episodes.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.skip_previous, color: Colors.white, size: 36),
                onPressed: widget.episodeIndex > 0
                    ? () => widget.onEpisodeChange(widget.episodeIndex - 1)
                    : null,
              ),
            IconButton(
              icon: Icon(
                widget.player.state.playing ? Icons.pause : Icons.play_arrow,
                color: Colors.white,
                size: 48,
              ),
              onPressed: () {
                if (widget.player.state.playing) {
                  widget.player.pause();
                } else {
                  widget.player.play();
                }
                setState(() {});
              },
            ),
            if (widget.episodes.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.skip_next, color: Colors.white, size: 36),
                onPressed: widget.episodeIndex + 1 < widget.episodes.length
                    ? () => widget.onEpisodeChange(widget.episodeIndex + 1)
                    : null,
              ),
          ],
        ),
        const Spacer(),
        // bottom
        Container(
          color: Colors.black38,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StreamBuilder<Duration>(
                stream: widget.player.stream.position,
                builder: (_, snap) {
                  final pos = snap.data ?? widget.player.state.position;
                  final dur = widget.player.state.duration;
                  final v = dur.inMilliseconds <= 0
                      ? 0.0
                      : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
                  return Slider(
                    value: v,
                    activeColor: _accent,
                    onChanged: (nv) {
                      setState(() => _scrubbing = true);
                      _scrubPosition = Duration(milliseconds: (nv * dur.inMilliseconds).round());
                    },
                    onChangeEnd: (nv) {
                      widget.player.seek(Duration(milliseconds: (nv * dur.inMilliseconds).round()));
                      setState(() => _scrubbing = false);
                      _startHideTimer();
                    },
                  );
                },
              ),
              Row(
                children: [
                  StreamBuilder<Duration>(
                    stream: widget.player.stream.position,
                    builder: (_, snap) => Text(
                      _format(snap.data ?? widget.player.state.position),
                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                  ),
                  const Text(' / ', style: TextStyle(color: Colors.white38, fontSize: 11)),
                  Text(
                    _format(widget.player.state.duration),
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.fast_forward, color: Colors.white, size: 20),
                    tooltip: 'Skip intro (+85s)',
                    onPressed: widget.onSkipIntro,
                  ),
                  IconButton(
                    icon: const Icon(Icons.speed, color: Colors.white, size: 20),
                    onPressed: () {
                      _sheetOpen = true;
                      _openSpeedSheet().then((_) => _sheetOpen = false);
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.aspect_ratio, color: Colors.white, size: 20),
                    onPressed: widget.onAspectRatioTap,
                  ),
                  IconButton(
                    icon: const Icon(Icons.subtitles_outlined, color: Colors.white, size: 20),
                    onPressed: () {
                      _sheetOpen = true;
                      showModalBottomSheet<void>(
                        context: context,
                        builder: (ctx) => SafeArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListTile(
                                title: const Text('Off'),
                                trailing: widget.selectedSubtitle == -1 ? const Icon(Icons.check) : null,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  widget.onSubtitleSelect(-1);
                                },
                              ),
                              for (var i = 0; i < widget.subtitleTracks.length; i++)
                                ListTile(
                                  title: Text('Track ${i + 1}'),
                                  trailing: widget.selectedSubtitle == i ? const Icon(Icons.check) : null,
                                  onTap: () {
                                    Navigator.pop(ctx);
                                    widget.onSubtitleSelect(i);
                                  },
                                ),
                            ],
                          ),
                        ),
                      ).then((_) {
                        _sheetOpen = false;
                        _startHideTimer();
                      });
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.audiotrack, color: Colors.white, size: 20),
                    onPressed: () => _openAudioSheet(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _format(Duration v) {
    final h = v.inHours;
    final m = v.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = v.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String _signed(int s) {
    if (s >= 0) return '+$s';
    return '$s';
  }
}

class _SpeedSheet extends StatelessWidget {
  const _SpeedSheet({required this.current, required this.onPick});
  final double current;
  final ValueChanged<double> onPick;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Speed', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [0.25, 0.5, 1.0, 1.25, 1.5, 2.0].map((v) {
                return ChoiceChip(
                  label: Text('${v}x'),
                  selected: (v - current).abs() < 0.01,
                  onSelected: (_) {
                    onPick(v);
                    Navigator.pop(context);
                  },
                );
              }).toList(),
            ),
            Slider(
              value: current.clamp(0.1, 4.0),
              min: 0.1,
              max: 4.0,
              divisions: 39,
              label: '${current.toStringAsFixed(2)}x',
              onChanged: (v) => onPick(v),
            ),
          ],
        ),
      ),
    );
  }
}
