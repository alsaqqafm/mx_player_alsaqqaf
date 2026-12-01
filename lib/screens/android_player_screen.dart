import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../services/system_control.dart';

class AndroidPlayerScreen extends StatefulWidget {
  final List<String> playlist;
  final int startIndex;

  const AndroidPlayerScreen({
    super.key,
    required this.playlist,
    this.startIndex = 0,
  });

  @override
  State<AndroidPlayerScreen> createState() => _AndroidPlayerScreenState();
}

class _AndroidPlayerScreenState extends State<AndroidPlayerScreen>
    with WidgetsBindingObserver {
  late final Player player;
  late final VideoController videoController;

  List<String> _playlist = [];
  int _currentIndex = 0;

  // حالة المشغل
  bool _controlsVisible = true;
  Timer? _hideTimer;
  double _currentSpeed = 1.0;
  bool _autoPlayNext = true;
  bool _backgroundPlayback = true; // مفعل افتراضياً لتلبية طلب المستخدم بالتشغيل عند إطفاء الشاشة
  bool _screenLocked = false;
  bool _autoRotate = true;
  BoxFit _videoFit = BoxFit.contain;
  bool _inNativePipMode = false;
  bool _inCustomMiniPlayer = false;

  // شريط التقدم
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _dragging = false;
  double _dragValue = 0;

  // إيماءات اللمس
  bool _isVerticalDrag = false;
  bool _isHorizontalDrag = false;
  bool _isRightSide = false;
  double _dragStartY = 0;
  double _dragStartX = 0;
  double _currentVolume = 0.5;
  double _currentBrightness = 0.5;
  double _startVolume = 0.5;
  double _startBrightness = 0.5;
  Duration _seekStartPosition = Duration.zero;
  Duration _seekOffset = Duration.zero;

  // مؤشرات الإيماءات الظاهرة
  bool _showVolumeIndicator = false;
  bool _showBrightnessIndicator = false;
  bool _showSeekIndicator = false;
  Timer? _indicatorHideTimer;
  Timer? _brightnessResetTimer;

  // رسالة الشرح المنبثقة فوق شريط التقدم (تستمر 4 ثوانٍ)
  String? _toastMessage;
  Timer? _toastTimer;

  // الاشتراكات
  late final StreamSubscription _posSub;
  late final StreamSubscription _durSub;
  late final StreamSubscription _endSub;
  late final StreamSubscription _widthSub;
  late final StreamSubscription _heightSub;
  late final StreamSubscription _playingSub;

  int _videoWidth = 0;
  int _videoHeight = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    player = Player();
    videoController = VideoController(player);

    _playlist = List.from(widget.playlist);
    _currentIndex = widget.startIndex.clamp(0, _playlist.length - 1);

    // تفعيل منع سكون المعالج لتشغيل الفيديو في الخلفية والشاشة مقفلة
    WakelockPlus.enable();
    SystemControl.acquireWakeLock();

    // إبقاء سطوع النظام حراً تماماً لكي لا يقفل اللوحة السريعة
    SystemControl.resetBrightness();

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _posSub = player.stream.position.listen((pos) {
      if (!_dragging && mounted) {
        setState(() => _position = pos);
      }
    });

    _durSub = player.stream.duration.listen((dur) {
      if (mounted) setState(() => _duration = dur);
    });

    _endSub = player.stream.completed.listen((done) {
      if (done && mounted) {
        if (_autoPlayNext && _playlist.length > 1) {
          _playNext();
        } else {
          Navigator.of(context).pop();
        }
      }
    });

    _playingSub = player.stream.playing.listen((isPlaying) {
      if (mounted) {
        SystemControl.updatePipActions(isPlaying: isPlaying);
      }
    });

    _widthSub = player.stream.width.listen((w) {
      if (w != null && mounted) {
        _videoWidth = w;
        _applySmartOrientation();
      }
    });

    _heightSub = player.stream.height.listen((h) {
      if (h != null && mounted) {
        _videoHeight = h;
        _applySmartOrientation();
      }
    });

    // الاستماع لأحداث وأزرار نافذة PiP المصغرة
    SystemControl.setPipHandler(
      onPipChanged: (inPip) {
        if (mounted) {
          setState(() {
            _inNativePipMode = inPip;
            if (inPip) {
              _controlsVisible = false;
            }
          });
        }
      },
      onPipAction: (action) {
        if (action == 'prev') {
          _playPrev();
        } else if (action == 'play_pause') {
          player.playOrPause();
        } else if (action == 'next') {
          _playNext();
        }
      },
    );

    _loadInitialSystemValues();
    _playAt(_currentIndex);
    _resetControlsTimer();
  }

  Future<void> _loadInitialSystemValues() async {
    _currentVolume = await SystemControl.getVolume();
  }

  // إظهار رسالة توضيحية أسفل الشاشة فوق شريط الفيديو لمدة 4 ثوانٍ
  void _showNotification(String message) {
    _toastTimer?.cancel();
    setState(() {
      _toastMessage = message;
    });
    _toastTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _toastMessage = null;
        });
      }
    });
  }

  void _applySmartOrientation() {
    if (!_autoRotate || _videoWidth == 0 || _videoHeight == 0) return;
    if (_videoWidth > _videoHeight) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  void _toggleManualOrientation() {
    setState(() => _autoRotate = !_autoRotate);
    if (!_autoRotate) {
      final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
      if (isLandscape) {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
        _showNotification('تم تدوير الشاشة إلى الوضع العمودي (يدوي)');
      } else {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        _showNotification('تم تدوير الشاشة إلى الوضع الأفقي (يدوي)');
      }
    } else {
      _applySmartOrientation();
      _showNotification('تم تفعيل التدوير التلقائي الذكي للشاشة');
    }
  }

  void _cycleVideoFit() {
    setState(() {
      if (_videoFit == BoxFit.contain) {
        _videoFit = BoxFit.cover;
        _showNotification('مقاس العرض: ملء الشاشة بالكامل (بدون حواف سوداء)');
      } else if (_videoFit == BoxFit.cover) {
        _videoFit = BoxFit.fill;
        _showNotification('مقاس العرض: تمديد الشاشة الكامل');
      } else {
        _videoFit = BoxFit.contain;
        _showNotification('مقاس العرض: النسبة الطبيعية للفيديو');
      }
    });
  }

  Future<void> _enterPipMode() async {
    _showNotification('تم تصغير الفيديو لشاشة عائمة مع أزرار التحكم');
    final w = _videoWidth > 0 ? _videoWidth : 16;
    final h = _videoHeight > 0 ? _videoHeight : 9;
    setState(() => _controlsVisible = false);

    final bool enteredNative = await SystemControl.enterPip(
      width: w,
      height: h,
      isPlaying: player.state.playing,
    );

    if (!enteredNative && mounted) {
      setState(() => _inCustomMiniPlayer = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      if (_backgroundPlayback) {
        // عند تفعيل زر التشغيل في الخلفية: يستمر الصوت في العمل حتى بعد إطفاء الشاشة أو تصغير التطبيق
        SystemControl.acquireWakeLock();
      } else {
        // عند تعطيل زر التشغيل في الخلفية: يتوقف الفيديو فوراً عند إطفاء الشاشة
        if (!_inNativePipMode && player.state.playing) {
          player.pause();
        }
      }
    } else if (state == AppLifecycleState.resumed) {
      SystemControl.resetBrightness();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _indicatorHideTimer?.cancel();
    _brightnessResetTimer?.cancel();
    _toastTimer?.cancel();
    _posSub.cancel();
    _durSub.cancel();
    _endSub.cancel();
    _playingSub.cancel();
    _widthSub.cancel();
    _heightSub.cancel();
    player.dispose();
    WakelockPlus.disable();
    SystemControl.releaseWakeLock();
    SystemControl.resetBrightness(); // تحرير السطوع نهائياً عند الخروج
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _playAt(int index) {
    if (index < 0 || index >= _playlist.length) return;
    setState(() => _currentIndex = index);
    player.open(Media(_playlist[index]));
    _showNotification('جاري تشغيل: $_currentTitle');
    SystemControl.updatePipActions(isPlaying: true);
  }

  void _playNext() {
    if (_playlist.isEmpty) return;
    final nextIndex = (_currentIndex + 1) % _playlist.length;
    _playAt(nextIndex);
  }

  void _playPrev() {
    if (_playlist.isEmpty) return;
    final prevIndex = (_currentIndex - 1 + _playlist.length) % _playlist.length;
    _playAt(prevIndex);
  }

  void _resetControlsTimer() {
    _hideTimer?.cancel();
    if (!_controlsVisible && mounted) {
      setState(() => _controlsVisible = true);
    }
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && player.state.playing && !_dragging && !_screenLocked) {
        setState(() => _controlsVisible = false);
      }
    });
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

  // ═══════════════ إيماءات اللمس (السطوع، الصوت، التقديم) ═══════════════

  void _handleVerticalDragStart(DragStartDetails details) {
    if (_screenLocked || _inNativePipMode || _inCustomMiniPlayer) return;
    final size = MediaQuery.of(context).size;
    _isVerticalDrag = true;
    _isHorizontalDrag = false;
    _dragStartY = details.globalPosition.dy;
    // النصف الأيمن للشاشة = صوت، النصف الأيسر = سطوع
    _isRightSide = details.globalPosition.dx > (size.width / 2);
    _startVolume = _currentVolume;
    _startBrightness = _currentBrightness;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_screenLocked || !_isVerticalDrag || _inNativePipMode || _inCustomMiniPlayer) return;
    final size = MediaQuery.of(context).size;
    final delta = (_dragStartY - details.globalPosition.dy) / (size.height * 0.7);

    if (_isRightSide) {
      final newVol = (_startVolume + delta).clamp(0.0, 1.0);
      _currentVolume = newVol;
      SystemControl.setVolume(newVol);
      setState(() {
        _showVolumeIndicator = true;
        _showBrightnessIndicator = false;
        _showSeekIndicator = false;
      });
    } else {
      final newBright = (_startBrightness + delta).clamp(0.01, 1.0);
      _currentBrightness = newBright;
      SystemControl.setBrightness(newBright);
      setState(() {
        _showBrightnessIndicator = true;
        _showVolumeIndicator = false;
        _showSeekIndicator = false;
      });

      // إعادة تحرير السطوع تلقائياً لكي لا تقفل اللوحة السريعة
      _brightnessResetTimer?.cancel();
      _brightnessResetTimer = Timer(const Duration(seconds: 3), () {
        SystemControl.resetBrightness();
      });
    }

    _indicatorHideTimer?.cancel();
    _indicatorHideTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() {
          _showVolumeIndicator = false;
          _showBrightnessIndicator = false;
        });
      }
    });
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _isVerticalDrag = false;
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (_screenLocked || _inNativePipMode || _inCustomMiniPlayer) return;
    _isHorizontalDrag = true;
    _isVerticalDrag = false;
    _dragStartX = details.globalPosition.dx;
    _seekStartPosition = _position;
    _seekOffset = Duration.zero;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (_screenLocked || !_isHorizontalDrag || _inNativePipMode || _inCustomMiniPlayer) return;
    final screenWidth = MediaQuery.of(context).size.width;
    final deltaX = details.globalPosition.dx - _dragStartX;
    final totalMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 60000;
    final seekMs = ((deltaX / screenWidth) * (totalMs * 0.35)).round();
    _seekOffset = Duration(milliseconds: seekMs);

    setState(() {
      _showSeekIndicator = true;
      _showVolumeIndicator = false;
      _showBrightnessIndicator = false;
    });
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (_screenLocked || _inNativePipMode || _inCustomMiniPlayer) return;
    _isHorizontalDrag = false;
    if (_showSeekIndicator) {
      final target = _seekStartPosition + _seekOffset;
      final clamped = Duration(
        milliseconds: target.inMilliseconds.clamp(0, _duration.inMilliseconds),
      );
      player.seek(clamped);
      _showNotification('تم الانتقال إلى: ${_fmt(clamped)}');
    }
    _indicatorHideTimer?.cancel();
    _indicatorHideTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) {
        setState(() {
          _showSeekIndicator = false;
          _seekOffset = Duration.zero;
        });
      }
    });
  }

  // ═══════════════ بناء الواجهة ═══════════════

  @override
  Widget build(BuildContext context) {
    final totalMs = _duration.inMilliseconds.toDouble();
    final posMs = (_dragging ? _dragValue : _position.inMilliseconds.toDouble())
        .clamp(0.0, totalMs > 0 ? totalMs : 1.0);

    // 1. إذا كان في وضع PiP الأصلي للنظام
    if (_inNativePipMode) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Video(
            controller: videoController,
            controls: NoVideoControls,
            fit: BoxFit.contain,
          ),
        ),
      );
    }

    // 2. إذا كان في وضع النافذة العائمة المصغرة
    if (_inCustomMiniPlayer) {
      return _buildFloatingMiniPlayer();
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. مساحة عرض الفيديو تملأ الشاشة مع ضبط المسافات والتناسب
          Positioned.fill(
            child: Video(
              controller: videoController,
              controls: NoVideoControls,
              fit: _videoFit,
            ),
          ),

          // 2. منطقة الإيماءات اللمسية
          if (!_screenLocked)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  setState(() {
                    _controlsVisible = !_controlsVisible;
                    if (_controlsVisible) {
                      _resetControlsTimer();
                    } else {
                      _hideTimer?.cancel();
                    }
                  });
                },
                onDoubleTap: () {
                  player.playOrPause();
                  _showNotification(player.state.playing ? 'تم إيقاف الفيديو' : 'تم تشغيل الفيديو');
                },
                onVerticalDragStart: _handleVerticalDragStart,
                onVerticalDragUpdate: _handleVerticalDragUpdate,
                onVerticalDragEnd: _handleVerticalDragEnd,
                onHorizontalDragStart: _handleHorizontalDragStart,
                onHorizontalDragUpdate: _handleHorizontalDragUpdate,
                onHorizontalDragEnd: _handleHorizontalDragEnd,
              ),
            ),

          // 3. أزرار التنقل الجانبية الشفافة على الأطراف (للتنقل السريع التالي/السابق)
          if (_controlsVisible && !_screenLocked && _playlist.length > 1) ...[
            // زر السابق الجانبي (يسار)
            Positioned(
              left: 14,
              top: 0,
              bottom: 0,
              child: Center(
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _playPrev,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.skip_previous_rounded, color: Colors.white, size: 36),
                    ),
                  ),
                ),
              ),
            ),

            // زر التالي الجانبي (يمين)
            Positioned(
              right: 14,
              top: 0,
              bottom: 0,
              child: Center(
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _playNext,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.skip_next_rounded, color: Colors.white, size: 36),
                    ),
                  ),
                ),
              ),
            ),
          ],

          // 4. مؤشر مستوى الصوت
          if (_showVolumeIndicator)
            _buildGestureIndicator(
              icon: _currentVolume == 0
                  ? Icons.volume_off_rounded
                  : _currentVolume < 0.5
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
              label: 'مستوى الصوت',
              valueText: '${(_currentVolume * 100).toInt()}%',
              progress: _currentVolume,
            ),

          // 5. مؤشر السطوع
          if (_showBrightnessIndicator)
            _buildGestureIndicator(
              icon: _currentBrightness < 0.35
                  ? Icons.brightness_low_rounded
                  : _currentBrightness < 0.75
                      ? Icons.brightness_medium_rounded
                      : Icons.brightness_high_rounded,
              label: 'سطوع الشاشة',
              valueText: '${(_currentBrightness * 100).toInt()}%',
              progress: _currentBrightness,
            ),

          // 6. مؤشر التقديم والتأخير
          if (_showSeekIndicator)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _seekOffset.isNegative
                          ? Icons.fast_rewind_rounded
                          : Icons.fast_forward_rounded,
                      color: const Color(0xFF2979FF),
                      size: 42,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _fmt(_seekStartPosition + _seekOffset),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_seekOffset.isNegative ? "" : "+"}${_fmt(_seekOffset)}',
                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),

          // 7. زر فك قفل الشاشة عند القفل
          if (_screenLocked)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => setState(() {
                  _controlsVisible = !_controlsVisible;
                  if (_controlsVisible) _resetControlsTimer();
                }),
                child: _controlsVisible
                    ? Center(
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.75),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white30, width: 2),
                          ),
                          child: IconButton(
                            iconSize: 42,
                            icon: const Icon(Icons.lock_open_rounded, color: Colors.white),
                            onPressed: () {
                              setState(() {
                                _screenLocked = false;
                                _resetControlsTimer();
                              });
                              _showNotification('تم فتح قفل الشاشة');
                            },
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),

          // 8. الشريط العلوي بالترتيب الدقيق المطلوب حسب الصورة (1 إلى 7)
          if (!_screenLocked)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedSlide(
                offset: _controlsVisible ? Offset.zero : const Offset(0, -1.2),
                duration: const Duration(milliseconds: 250),
                child: AnimatedOpacity(
                  opacity: _controlsVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 250),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: _buildOrderedTopBar(),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // 9. الرسالة المنبثقة التوضيحية (تظهر فوق شريط التقدم بالأسفل وتستمر 4 ثوانٍ)
          if (_toastMessage != null)
            Positioned(
              bottom: 95,
              left: 20,
              right: 20,
              child: Center(
                child: AnimatedOpacity(
                  opacity: 1.0,
                  duration: const Duration(milliseconds: 200),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xE61E222D),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white24, width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.info_outline_rounded, color: Color(0xFF2979FF), size: 18),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _toastMessage!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // 10. الشريط السفلي (شريط التقدم والأزرار الرئيسية مع ضبط المسافات)
          if (!_screenLocked)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: AnimatedSlide(
                offset: _controlsVisible ? Offset.zero : const Offset(0, 1.2),
                duration: const Duration(milliseconds: 250),
                child: AnimatedOpacity(
                  opacity: _controlsVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 250),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      child: SafeArea(
                        top: false,
                        child: _buildBottomControls(posMs, totalMs),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ═══════════════ الشريط العلوي المرتب بدقة حسب الصورة المرسلة ═══════════════
  Widget _buildOrderedTopBar() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // زر الرجوع
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            tooltip: 'رجوع',
            onPressed: () => Navigator.of(context).pop(),
          ),

          // شعار التطبيق
          Image.asset(
            'assets/images/app_logo.png',
            width: 26,
            height: 26,
            errorBuilder: (_, __, ___) => const Icon(
              Icons.play_circle_filled,
              color: Color(0xFFFF0000),
              size: 26,
            ),
          ),
          const SizedBox(width: 8),

          // اسم الفيديو
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              _currentTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 6),

          // ─── الأزرار المرتبة بدقة حسب الصورة (1 إلى 7) ───

          // 1. زر تدوير الشاشة (رقم 1 في الصورة)
          IconButton(
            icon: Icon(
              _autoRotate ? Icons.screen_rotation_rounded : Icons.screen_lock_rotation_rounded,
              color: _autoRotate ? const Color(0xFF2979FF) : Colors.white,
              size: 22,
            ),
            tooltip: _autoRotate ? 'تدوير تلقائي مفعل' : 'تدوير يدوي',
            onPressed: _toggleManualOrientation,
          ),

          // 2. زر مقاس العرض (رقم 2 في الصورة)
          IconButton(
            icon: Icon(
              _videoFit == BoxFit.cover
                  ? Icons.aspect_ratio_rounded
                  : _videoFit == BoxFit.fill
                      ? Icons.fit_screen_rounded
                      : Icons.crop_free_rounded,
              color: Colors.white,
              size: 22,
            ),
            tooltip: 'مقاس العرض',
            onPressed: _cycleVideoFit,
          ),

          // 3. زر الشاشة المصغرة العائمة PiP (رقم 3 في الصورة)
          IconButton(
            icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 22),
            tooltip: 'شاشة عائمة مصغرة',
            onPressed: _enterPipMode,
          ),

          // 4. زر قفل الشاشة (رقم 4 في الصورة)
          IconButton(
            icon: const Icon(Icons.lock_outline_rounded, color: Colors.white, size: 22),
            tooltip: 'قفل الشاشة',
            onPressed: () {
              setState(() {
                _screenLocked = true;
                _controlsVisible = false;
              });
              _showNotification('تم قفل الشاشة لمنع اللمس غير المقصود');
            },
          ),

          // 5. زر السرعة (رقم 5 في الصورة)
          _buildSpeedButton(),

          // 6. زر تشغيل التالي تلقائياً (رقم 6 في الصورة)
          IconButton(
            icon: Icon(
              _autoPlayNext ? Icons.playlist_play_rounded : Icons.playlist_remove_rounded,
              color: _autoPlayNext ? const Color(0xFF2979FF) : Colors.white60,
              size: 22,
            ),
            tooltip: _autoPlayNext ? 'التشغيل التلقائي مفعل' : 'التشغيل التلقائي معطل',
            onPressed: () {
              setState(() => _autoPlayNext = !_autoPlayNext);
              _showNotification(
                _autoPlayNext
                    ? 'تم تفعيل تشغيل الفيديو التالي تلقائياً عند انتهاء الفيديو'
                    : 'تم تعطيل التشغيل التلقائي (سيخرج عند انتهاء الفيديو)',
              );
            },
          ),

          // 7. زر التشغيل في الخلفية عند إطفاء الشاشة (رقم 7 في الصورة)
          IconButton(
            icon: Icon(
              _backgroundPlayback
                  ? Icons.mobile_screen_share_rounded
                  : Icons.screen_lock_portrait_rounded,
              color: _backgroundPlayback ? const Color(0xFF2979FF) : Colors.white60,
              size: 22,
            ),
            tooltip: _backgroundPlayback
                ? 'تشغيل في الخلفية عند قفل الشاشة (مفعل)'
                : 'تشغيل في الخلفية عند قفل الشاشة (معطل)',
            onPressed: () {
              setState(() => _backgroundPlayback = !_backgroundPlayback);
              if (_backgroundPlayback) {
                SystemControl.acquireWakeLock();
              }
              _showNotification(
                _backgroundPlayback
                    ? 'تم تفعيل تشغيل الفيديو في الخلفية عندما تكون الشاشة مقفلة'
                    : 'تم تعطيل التشغيل في الخلفية (سيتوقف عند إقفال الشاشة)',
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSpeedButton() {
    return PopupMenuButton<double>(
      tooltip: 'سرعة التشغيل',
      initialValue: _currentSpeed,
      color: const Color(0xFF222630),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      icon: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white12,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '${_currentSpeed}x',
          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
        ),
      ),
      onSelected: (speed) {
        setState(() => _currentSpeed = speed);
        player.setRate(speed);
        _showNotification('تم ضبط سرعة التشغيل على: ${speed}x');
      },
      itemBuilder: (ctx) => [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
          .map((s) => PopupMenuItem(
                value: s,
                child: Row(
                  children: [
                    if (s == _currentSpeed)
                      const Icon(Icons.check_rounded, color: Color(0xFF2979FF), size: 18)
                    else
                      const SizedBox(width: 18),
                    const SizedBox(width: 8),
                    Text('${s}x', style: const TextStyle(color: Colors.white)),
                  ],
                ),
              ))
          .toList(),
    );
  }

  // ═══════════════ الشريط السفلي ═══════════════
  Widget _buildBottomControls(double posMs, double totalMs) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // شريط السحب والتمرير
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: const Color(0xFF2979FF),
            inactiveTrackColor: Colors.white24,
            thumbColor: const Color(0xFF2979FF),
            overlayColor: const Color(0x332979FF),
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
            onChanged: (v) => setState(() => _dragValue = v),
            onChangeEnd: (v) async {
              final target = Duration(milliseconds: v.round());
              setState(() {
                _position = target;
                _dragValue = v;
              });
              await player.seek(target);
              _showNotification('تم الانتقال إلى: ${_fmt(target)}');
              Future.delayed(const Duration(milliseconds: 250), () {
                if (mounted) {
                  setState(() => _dragging = false);
                  _resetControlsTimer();
                }
              });
            },
          ),
        ),

        // الأزرار وأوقات التشغيل
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Text(
                '${_fmt(_dragging ? Duration(milliseconds: _dragValue.round()) : _position)} / ${_fmt(_duration)}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),

              const Spacer(),

              // الفيديو السابق
              IconButton(
                icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 30),
                tooltip: 'الفيديو السابق',
                onPressed: _playPrev,
              ),

              // رجوع 10 ثواني
              IconButton(
                icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 28),
                tooltip: 'رجوع 10 ثواني',
                onPressed: () {
                  final target = _position - const Duration(seconds: 10);
                  player.seek(target);
                  _showNotification('رجوع 10 ثواني');
                },
              ),

              // تشغيل / إيقاف
              StreamBuilder<bool>(
                stream: player.stream.playing,
                builder: (ctx, snap) {
                  final isPlaying = snap.data ?? false;
                  return IconButton(
                    iconSize: 52,
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: Colors.white,
                    ),
                    onPressed: () {
                      player.playOrPause();
                      _showNotification(isPlaying ? 'تم إيقاف الفيديو مؤقتاً' : 'تم استئناف تشغيل الفيديو');
                    },
                  );
                },
              ),

              // تقديم 10 ثواني
              IconButton(
                icon: const Icon(Icons.forward_10_rounded, color: Colors.white, size: 28),
                tooltip: 'تقديم 10 ثواني',
                onPressed: () {
                  final target = _position + const Duration(seconds: 10);
                  player.seek(target);
                  _showNotification('تقديم 10 ثواني');
                },
              ),

              // الفيديو التالي
              IconButton(
                icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 30),
                tooltip: 'الفيديو التالي',
                onPressed: _playNext,
              ),

              const Spacer(),

              // مؤشر الفيديوهات
              Text(
                '${_currentIndex + 1}/${_playlist.length}',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ═══════════════ الشاشة العائمة المصغرة (المشغل المصغر الداخلي) ═══════════════
  Widget _buildFloatingMiniPlayer() {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned(
            right: 16,
            bottom: 40,
            width: 250,
            height: 145,
            child: Material(
              elevation: 12,
              borderRadius: BorderRadius.circular(16),
              color: Colors.black,
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Video(
                    controller: videoController,
                    controls: NoVideoControls,
                    fit: BoxFit.cover,
                  ),
                  Container(
                    color: Colors.black.withValues(alpha: 0.35),
                  ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                              tooltip: 'إغلاق الفيديو تماماً',
                              onPressed: () {
                                player.stop();
                                Navigator.of(context).pop();
                              },
                            ),
                            const Spacer(),
                            IconButton(
                              icon: const Icon(Icons.open_in_full_rounded, color: Colors.white, size: 18),
                              tooltip: 'فتح بالحجم الكامل',
                              onPressed: () {
                                setState(() => _inCustomMiniPlayer = false);
                              },
                            ),
                          ],
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 24),
                            onPressed: _playPrev,
                          ),
                          StreamBuilder<bool>(
                            stream: player.stream.playing,
                            builder: (ctx, snap) => IconButton(
                              iconSize: 36,
                              icon: Icon(
                                (snap.data ?? false)
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_filled_rounded,
                                color: Colors.white,
                              ),
                              onPressed: player.playOrPause,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 24),
                            onPressed: _playNext,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGestureIndicator({
    required IconData icon,
    required String label,
    required String valueText,
    required double progress,
  }) {
    return Center(
      child: Container(
        width: 140,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 36),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation(Color(0xFF2979FF)),
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              valueText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
