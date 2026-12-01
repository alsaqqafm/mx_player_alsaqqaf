import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import 'screens/android_home_screen.dart';

// ─── Win32 API لمنع السكون في اللابتوب والتشغيل في الخلفية ────────────────────
typedef _SetThreadExecutionStateC = Uint32 Function(Uint32 esFlags);
typedef _SetThreadExecutionStateDart = int Function(int esFlags);

class LaptopPowerManager {
  static const int _esContinuous = 0x80000000;
  static const int _esSystemRequired = 0x00000001;
  static const int _esDisplayRequired = 0x00000002;
  static const int _esAwayModeRequired = 0x00000040;

  static _SetThreadExecutionStateDart? _setThreadExecutionState;
  static bool _initialized = false;

  static void _init() {
    if (_initialized || !Platform.isWindows) return;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      _setThreadExecutionState = kernel32.lookupFunction<
          _SetThreadExecutionStateC, _SetThreadExecutionStateDart>(
          'SetThreadExecutionState');
      _initialized = true;
    } catch (_) {}
  }

  static void keepAlive({bool keepDisplay = true}) {
    _init();
    if (_setThreadExecutionState != null) {
      final flags = _esContinuous |
          _esSystemRequired |
          _esAwayModeRequired |
          (keepDisplay ? _esDisplayRequired : 0);
      _setThreadExecutionState!(flags);
    }
  }

  static void reset() {
    _init();
    if (_setThreadExecutionState != null) {
      _setThreadExecutionState!(_esContinuous);
    }
  }
}

// ─── نقطة الدخول الرئيسية ───────────────────────────────────────────────────
void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  runApp(MaterialApp(
    title: 'Max Alsaqaf Player',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const MaterialScrollBehavior().copyWith(
      dragDevices: {
        PointerDeviceKind.mouse,
        PointerDeviceKind.touch,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      },
    ),
    theme: ThemeData.dark().copyWith(
      primaryColor: const Color(0xFFFF0000),
      scaffoldBackgroundColor: Colors.black,
    ),
    home: Platform.isAndroid
        ? const AndroidHomeScreen()
        : MaxAlsaqafPlayer(args: args),
  ));
}

// ─── شاشة المشغل (ويندوز) ────────────────────────────────────────────────────
class MaxAlsaqafPlayer extends StatefulWidget {
  final List<String> args;
  const MaxAlsaqafPlayer({super.key, this.args = const []});
  @override
  State<MaxAlsaqafPlayer> createState() => _MaxAlsaqafPlayerState();
}

class _MaxAlsaqafPlayerState extends State<MaxAlsaqafPlayer>
    with WidgetsBindingObserver {
  static const _windowChannel = MethodChannel('max_alsaqaf/window');

  late final Player player = Player();
  late final VideoController controller = VideoController(player);

  final List<String> _playlist = [];
  int _currentIndex = 0;
  final ScrollController _playlistScrollController = ScrollController();

  bool _controlsVisible = true;
  Timer? _hideTimer;
  double _currentSpeed = 1.0;
  bool _isFullscreen = false;

  // شريط التقدم (Seekbar) مع معالجة السحب السلس بدون وميض
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _dragging = false;
  double _dragValue = 0;

  late final StreamSubscription _posSub;
  late final StreamSubscription _durSub;
  late final StreamSubscription _endSub;
  late final StreamSubscription _playSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // تفعيل منع سكون اللابتوب وبقاء الشاشة نشطة
    WakelockPlus.enable();
    LaptopPowerManager.keepAlive(keepDisplay: true);

    _posSub = player.stream.position.listen((pos) {
      if (!_dragging && mounted) {
        setState(() => _position = pos);
      }
    });

    _durSub = player.stream.duration.listen((dur) {
      if (mounted) setState(() => _duration = dur);
    });

    _endSub = player.stream.completed.listen((done) {
      if (done && mounted) _playNext();
    });

    _playSub = player.stream.playing.listen((isPlaying) {
      if (isPlaying) {
        LaptopPowerManager.keepAlive(keepDisplay: true);
      } else {
        LaptopPowerManager.keepAlive(keepDisplay: false);
      }
    });

    // تشغيل ملف إذا تم تمريره كمدخل للبرنامج
    if (widget.args.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadFromArgs(widget.args);
      });
    }

    _resetControlsTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (player.state.playing) {
        LaptopPowerManager.keepAlive(keepDisplay: false);
      }
    } else if (state == AppLifecycleState.resumed) {
      if (player.state.playing) {
        LaptopPowerManager.keepAlive(keepDisplay: true);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playlistScrollController.dispose();
    _hideTimer?.cancel();
    _posSub.cancel();
    _durSub.cancel();
    _endSub.cancel();
    _playSub.cancel();
    player.dispose();
    WakelockPlus.disable();
    LaptopPowerManager.reset();
    super.dispose();
  }

  void _loadFromArgs(List<String> args) {
    final file = args.first;
    if (!File(file).existsSync()) return;
    final dir = p.dirname(file);
    _loadFolder(dir, startFile: file);
  }

  void _loadFolder(String dir, {String? startFile}) {
    const supported = [
      '.mp4', '.mkv', '.avi', '.mov', '.mp3', '.wav', '.webm', '.flv', '.wmv', '.m4v'
    ];
    try {
      final files = Directory(dir)
          .listSync()
          .whereType<File>()
          .where((f) => supported.contains(p.extension(f.path).toLowerCase()))
          .map((f) => f.path)
          .toList()
        ..sort();

      if (files.isEmpty) return;
      setState(() {
        _playlist
          ..clear()
          ..addAll(files);
        _currentIndex = startFile != null
            ? files.indexWhere((f) => f == startFile).clamp(0, files.length - 1)
            : 0;
      });
      _playAt(_currentIndex);
    } catch (_) {}
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: true,
    );
    if (result == null) return;
    final paths = result.paths.whereType<String>().toList();
    if (paths.isEmpty) return;
    setState(() {
      _playlist
        ..clear()
        ..addAll(paths);
      _currentIndex = 0;
    });
    _playAt(0);
  }

  void _playAt(int index) {
    if (index < 0 || index >= _playlist.length) return;
    setState(() => _currentIndex = index);
    player.open(Media(_playlist[index]));
    LaptopPowerManager.keepAlive(keepDisplay: true);

    // تمرير شريط الفيديوهات المصغر في الأسفل تلقائياً ليكون الفيديو النشط ظاهراً
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_playlistScrollController.hasClients) {
        final double targetOffset = (index * 130.0) - 100.0;
        _playlistScrollController.animateTo(
          targetOffset.clamp(
            0.0,
            _playlistScrollController.position.maxScrollExtent,
          ),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _playNext() {
    if (_playlist.isEmpty) return;
    _playAt((_currentIndex + 1) % _playlist.length);
  }

  void _playPrev() {
    if (_playlist.isEmpty) return;
    _playAt((_currentIndex - 1 + _playlist.length) % _playlist.length);
  }

  // إظهار الأزرار ثم إخفائها تلقائياً بعد فترة من السكون
  void _resetControlsTimer() {
    _hideTimer?.cancel();
    if (!_controlsVisible && mounted) {
      setState(() => _controlsVisible = true);
    }
    // في ملء الشاشة تختفي الأشرطة بسرعة (بعد ثانيتين) لصفاء الشاشة
    final duration = _isFullscreen
        ? const Duration(milliseconds: 2000)
        : const Duration(seconds: 4);
    _hideTimer = Timer(duration, () {
      if (mounted && player.state.playing && !_dragging) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  // ملء الشاشة الكامل الحقيقي (True Borderless Fullscreen) وإخفاء الأشرطة فوراً
  Future<void> _toggleFullscreen() async {
    try {
      if (Platform.isWindows) {
        final dynamic res = await _windowChannel.invokeMethod('toggleFullscreen');
        final bool isFull = res is bool ? res : !_isFullscreen;
        setState(() {
          _isFullscreen = isFull;
          if (_isFullscreen) {
            _controlsVisible = false;
            _hideTimer?.cancel();
          } else {
            _controlsVisible = true;
            _resetControlsTimer();
          }
        });
      } else {
        setState(() {
          _isFullscreen = !_isFullscreen;
          if (_isFullscreen) {
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
            _controlsVisible = false;
            _hideTimer?.cancel();
          } else {
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
            _controlsVisible = true;
            _resetControlsTimer();
          }
        });
      }
    } catch (_) {
      setState(() {
        _isFullscreen = !_isFullscreen;
        if (_isFullscreen) {
          _controlsVisible = false;
          _hideTimer?.cancel();
        } else {
          _controlsVisible = true;
          _resetControlsTimer();
        }
      });
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String get _currentTitle => _playlist.isNotEmpty
      ? p.basenameWithoutExtension(_playlist[_currentIndex])
      : 'Max Alsaqaf Player';

  @override
  Widget build(BuildContext context) {
    final totalMs = _duration.inMilliseconds.toDouble();
    final posMs = (_dragging ? _dragValue : _position.inMilliseconds.toDouble())
        .clamp(0.0, totalMs > 0 ? totalMs : 1.0);

    return Scaffold(
      backgroundColor: Colors.black,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): player.playOrPause,
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              player.seek(_position + const Duration(seconds: 10)),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              player.seek(_position - const Duration(seconds: 10)),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              player.setVolume((player.state.volume + 5).clamp(0, 100)),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              player.setVolume((player.state.volume - 5).clamp(0, 100)),
          const SingleActivator(LogicalKeyboardKey.keyN): _playNext,
          const SingleActivator(LogicalKeyboardKey.keyP): _playPrev,
          const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_isFullscreen) _toggleFullscreen();
          },
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pickFiles,
        },
        child: Focus(
          autofocus: true,
          child: Listener(
            onPointerSignal: (pointerSignal) {
              if (pointerSignal is PointerScrollEvent) {
                if (pointerSignal.scrollDelta.dy < 0) {
                  // تحريك عجلة الماوس للأعلى: رفع مستوى الصوت
                  final newVol = (player.state.volume + 5.0).clamp(0.0, 100.0);
                  player.setVolume(newVol);
                  _resetControlsTimer();
                } else if (pointerSignal.scrollDelta.dy > 0) {
                  // تحريك عجلة الماوس للأسفل: خفض مستوى الصوت
                  final newVol = (player.state.volume - 5.0).clamp(0.0, 100.0);
                  player.setVolume(newVol);
                  _resetControlsTimer();
                }
              }
            },
            child: MouseRegion(
              onHover: (_) => _resetControlsTimer(),
              cursor: _controlsVisible ? MouseCursor.defer : SystemMouseCursors.none,
              child: Stack(
              children: [
                // 1. مساحة عرض الفيديو تملأ الشاشة كاملة 100%
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      // نقرة واحدة: إظهار أو إخفاء أشرطة التحكم فوراً
                      setState(() {
                        _controlsVisible = !_controlsVisible;
                        if (_controlsVisible) {
                          _resetControlsTimer();
                        } else {
                          _hideTimer?.cancel();
                        }
                      });
                    },
                    onDoubleTap: _toggleFullscreen,
                    child: Video(
                      controller: controller,
                      controls: NoVideoControls,
                    ),
                  ),
                ),

                // 2. تدرج الظل العلوي (يختفي تماماً عند إخفاء الأزرار)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 90,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 250),
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                    ),
                  ),
                ),

                // 3. الشريط العلوي (ينزلق ويختفي تماماً عند ملء الشاشة)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedSlide(
                    offset: _controlsVisible ? Offset.zero : const Offset(0, -1.2),
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 250),
                      child: IgnorePointer(
                        ignoring: !_controlsVisible,
                        child: _buildTopBar(),
                      ),
                    ),
                  ),
                ),

                // 4. تدرج الظل السفلي (يختفي تماماً)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: 220,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 250),
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xEE000000), Colors.transparent],
                        ),
                      ),
                    ),
                  ),
                ),

                // 5. شريط التحكم السفلي (ينزلق ويختفي تماماً عند ملء الشاشة)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedSlide(
                    offset: _controlsVisible ? Offset.zero : const Offset(0, 1.2),
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 250),
                      child: IgnorePointer(
                        ignoring: !_controlsVisible,
                        child: _buildBottomControls(posMs, totalMs),
                      ),
                    ),
                  ),
                ),

                // 6. أسهم التنقل السريع على الأطراف (تختفي أيضاً عند إخفاء الأشرطة)
                if (_playlist.length > 1) ...[
                  Positioned(
                    left: 16,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: _controlsVisible ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 250),
                        child: IgnorePointer(
                          ignoring: !_controlsVisible,
                          child: _buildSideBtn(Icons.skip_previous, _playPrev),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: _controlsVisible ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 250),
                        child: IgnorePointer(
                          ignoring: !_controlsVisible,
                          child: _buildSideBtn(Icons.skip_next, _playNext),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildTopBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          Image.asset(
            'assets/images/app_logo.png',
            width: 32,
            height: 32,
            errorBuilder: (_, __, ___) => const Icon(
              Icons.play_circle_filled,
              color: Color(0xFFFF0000),
              size: 32,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _currentTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _buildSpeedButton(),
          const SizedBox(width: 8),
          _buildIconBtn(Icons.folder_open, 'فتح ملفات (Ctrl+O)', _pickFiles),
          const SizedBox(width: 4),
          _buildIconBtn(
            _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            _isFullscreen ? 'خروج من ملء الشاشة (Esc)' : 'ملء الشاشة كاملة (F)',
            _toggleFullscreen,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomControls(double posMs, double totalMs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // شريط الفيديوهات المصغر في الأسفل (Playlist Strip) مع دعم سحب الماوس وأزرار التمرير
          if (_playlist.length > 1)
            Container(
              height: 48,
              margin: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left, color: Colors.white70),
                    tooltip: 'تمرير لليسار',
                    onPressed: () {
                      if (_playlistScrollController.hasClients) {
                        _playlistScrollController.animateTo(
                          (_playlistScrollController.offset - 250.0).clamp(
                            0.0,
                            _playlistScrollController.position.maxScrollExtent,
                          ),
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeInOut,
                        );
                      }
                    },
                  ),
                  Expanded(
                    child: ScrollConfiguration(
                      behavior: const MaterialScrollBehavior().copyWith(
                        dragDevices: {
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.touch,
                          PointerDeviceKind.trackpad,
                          PointerDeviceKind.stylus,
                        },
                      ),
                      child: ListView.builder(
                        controller: _playlistScrollController,
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: _playlist.length,
                        itemBuilder: (ctx, i) {
                          final isActive = i == _currentIndex;
                          return InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _playAt(i),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: isActive ? const Color(0xFFFF0000) : Colors.white12,
                                borderRadius: BorderRadius.circular(16),
                                border: isActive
                                    ? Border.all(color: Colors.white, width: 1.5)
                                    : null,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isActive ? Icons.play_arrow : Icons.movie_outlined,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    p.basenameWithoutExtension(_playlist[i]),
                                    style: TextStyle(
                                      color: isActive ? Colors.white : Colors.white70,
                                      fontSize: 12,
                                      fontWeight:
                                          isActive ? FontWeight.bold : FontWeight.normal,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, color: Colors.white70),
                    tooltip: 'تمرير لليمين',
                    onPressed: () {
                      if (_playlistScrollController.hasClients) {
                        _playlistScrollController.animateTo(
                          (_playlistScrollController.offset + 250.0).clamp(
                            0.0,
                            _playlistScrollController.position.maxScrollExtent,
                          ),
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeInOut,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),

          // شريط السحب والتمرير للفيديو (Seekbar) مع معالجة السحب السلس
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              activeTrackColor: const Color(0xFFFF0000),
              inactiveTrackColor: Colors.white24,
              thumbColor: const Color(0xFFFF0000),
              overlayColor: const Color(0x44FF0000),
            ),
            child: Slider(
              min: 0,
              max: totalMs > 0 ? totalMs : 1.0,
              value: posMs,
              onChangeStart: (v) {
                _hideTimer?.cancel();
                setState(() {
                  _dragging = true;
                  _dragValue = v;
                });
              },
              onChanged: (v) {
                setState(() => _dragValue = v);
              },
              onChangeEnd: (v) async {
                final target = Duration(milliseconds: v.round());
                setState(() {
                  _position = target;
                  _dragValue = v;
                });
                await player.seek(target);
                // تأخير بسيط لمنع وميض الشريط قبل وصول بيانات الموضع الجديد
                Future.delayed(const Duration(milliseconds: 250), () {
                  if (mounted) {
                    setState(() => _dragging = false);
                    _resetControlsTimer();
                  }
                });
              },
            ),
          ),

          // أزرار التحكم بالتشغيل والأوقات والصوت
          Row(
            children: [
              Text(
                '${_fmt(_dragging ? Duration(milliseconds: _dragValue.round()) : _position)} / ${_fmt(_duration)}',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const Spacer(),

              _buildIconBtn(Icons.skip_previous, 'السابق (P)', _playPrev),
              _buildIconBtn(Icons.replay_10, 'رجوع 10 ثواني', () {
                player.seek(_position - const Duration(seconds: 10));
              }),
              StreamBuilder<bool>(
                stream: player.stream.playing,
                builder: (ctx, snap) => IconButton(
                  iconSize: 52,
                  icon: Icon(
                    (snap.data ?? false)
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                    color: Colors.white,
                  ),
                  onPressed: player.playOrPause,
                ),
              ),
              _buildIconBtn(Icons.forward_10, 'تقديم 10 ثواني', () {
                player.seek(_position + const Duration(seconds: 10));
              }),
              _buildIconBtn(Icons.skip_next, 'التالي (N)', _playNext),

              const Spacer(),

              _buildVolumeControl(),
              const SizedBox(width: 4),
              _buildIconBtn(
                _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                _isFullscreen ? 'خروج من ملء الشاشة (Esc)' : 'ملء الشاشة كاملة (F)',
                _toggleFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSideBtn(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.black45,
      borderRadius: BorderRadius.circular(40),
      child: InkWell(
        borderRadius: BorderRadius.circular(40),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(icon, color: Colors.white70, size: 36),
        ),
      ),
    );
  }

  Widget _buildIconBtn(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        icon: Icon(icon, color: Colors.white),
        onPressed: onTap,
        iconSize: 28,
      ),
    );
  }

  Widget _buildSpeedButton() {
    return PopupMenuButton<double>(
      tooltip: 'سرعة التشغيل',
      initialValue: _currentSpeed,
      color: Colors.grey[900],
      icon: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white12,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.speed, color: Colors.white, size: 18),
            const SizedBox(width: 4),
            Text('${_currentSpeed}x',
                style: const TextStyle(color: Colors.white, fontSize: 13)),
          ],
        ),
      ),
      onSelected: (speed) {
        setState(() => _currentSpeed = speed);
        player.setRate(speed);
      },
      itemBuilder: (ctx) => [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
          .map((s) => PopupMenuItem(
                value: s,
                child: Row(
                  children: [
                    if (s == _currentSpeed)
                      const Icon(Icons.check, color: Color(0xFFFF0000), size: 16)
                    else
                      const SizedBox(width: 16),
                    const SizedBox(width: 8),
                    Text('${s}x', style: const TextStyle(color: Colors.white)),
                  ],
                ),
              ))
          .toList(),
    );
  }

  Widget _buildVolumeControl() {
    return StreamBuilder<double>(
      stream: player.stream.volume,
      builder: (ctx, snap) {
        final vol = snap.data ?? 100.0;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                vol == 0
                    ? Icons.volume_off
                    : vol < 50
                        ? Icons.volume_down
                        : Icons.volume_up,
                color: Colors.white,
                size: 24,
              ),
              onPressed: () => player.setVolume(vol > 0 ? 0 : 100),
            ),
            SizedBox(
              width: 85,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                ),
                child: Slider(
                  min: 0,
                  max: 100,
                  value: vol.clamp(0.0, 100.0),
                  onChanged: (v) => player.setVolume(v),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
