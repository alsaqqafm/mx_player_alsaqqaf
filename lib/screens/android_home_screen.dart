import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../models/video_item.dart';
import '../services/media_scanner.dart';
import '../services/system_control.dart';
import 'android_player_screen.dart';

class AndroidHomeScreen extends StatefulWidget {
  final String? intentVideoPath;
  static const String serialNumber = 'MX-2026-9842-ALSAQAF';
  static const String appVersion = '1.0.2';

  const AndroidHomeScreen({super.key, this.intentVideoPath});

  @override
  State<AndroidHomeScreen> createState() => _AndroidHomeScreenState();
}

class _AndroidHomeScreenState extends State<AndroidHomeScreen> {
  List<VideoItem> _allVideos = [];
  List<VideoItem> _displayedVideos = [];
  Map<String, List<VideoItem>> _folders = {};
  bool _loading = true;
  String? _error;

  ViewMode _viewMode = ViewMode.folders;
  SortBy _sortBy = SortBy.size;
  bool _ascending = false;
  String? _currentFolder;

  final Map<String, Uint8List?> _thumbnailCache = {};
  final ScrollController _scrollController = ScrollController();

  // إدارة سحب شريط التمرير الجانبي السريع
  double _scrollThumbPosition = 0.0;
  bool _isDraggingThumb = false;

  // خروج بالضغط 3 مرات
  int _backPressCount = 0;
  Timer? _backPressTimer;

  @override
  void initState() {
    super.initState();
    _initApp();
    _scrollController.addListener(_updateScrollThumb);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateScrollThumb);
    _scrollController.dispose();
    _backPressTimer?.cancel();
    super.dispose();
  }

  void _updateScrollThumb() {
    if (!_scrollController.hasClients || _isDraggingThumb) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) {
      if (_scrollThumbPosition != 0.0) setState(() => _scrollThumbPosition = 0.0);
      return;
    }
    final pos = (_scrollController.offset / max).clamp(0.0, 1.0);
    setState(() => _scrollThumbPosition = pos);
  }

  Future<void> _initApp() async {
    // الاستماع لـ Intent
    SystemControl.setIntentHandler((videoPath) {
      if (mounted) _openVideoDirectly(videoPath);
    });

    final intentPath = widget.intentVideoPath ?? await SystemControl.getIntentVideo();
    if (intentPath != null && intentPath.isNotEmpty) {
      _openVideoDirectly(intentPath);
    }

    await _requestPermissions();
    await _loadVideos();
  }

  void _openVideoDirectly(String videoPath) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final siblings = MediaScanner.getFolderSiblings(videoPath);
      final index = siblings.indexOf(videoPath).clamp(0, siblings.length - 1);
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AndroidPlayerScreen(
          playlist: siblings,
          startIndex: index,
        ),
      ));
    });
  }

  Future<void> _requestPermissions() async {
    if (Platform.isAndroid) {
      await MediaScanner.requestPermissions();
    }
  }

  Future<void> _loadVideos() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      _allVideos = await MediaScanner.scanAllVideos();
      _folders = MediaScanner.groupByFolder(_allVideos);
      _applySort();
      setState(() => _loading = false);

      // تحميل متوازي سريع للصور
      _loadThumbnailsInBackground();
    } catch (e) {
      setState(() {
        _loading = false;
        _error = 'حدث خطأ أثناء تحميل الفيديوهات: $e';
      });
    }
  }

  void _applySort() {
    if (_currentFolder != null) {
      _displayedVideos = MediaScanner.sortVideos(
        _folders[_currentFolder!] ?? [],
        _sortBy,
        _ascending,
      );
    } else {
      _displayedVideos = MediaScanner.sortVideos(_allVideos, _sortBy, _ascending);
    }
  }

  void _loadThumbnailsInBackground() {
    // تحميل الصور تدريجياً لعدم تعطيل سلاسة القائمة
    for (int i = 0; i < _allVideos.length; i++) {
      final video = _allVideos[i];
      if (_thumbnailCache.containsKey(video.path)) continue;

      MediaScanner.getThumbnail(video.path).then((thumb) {
        if (mounted && thumb != null) {
          setState(() {
            _thumbnailCache[video.path] = thumb;
          });
        }
      });
    }
  }

  void _openVideo(VideoItem video) {
    List<String> playlist;
    int startIndex;

    if (_currentFolder != null) {
      final folderVideos = MediaScanner.sortVideos(
        _folders[_currentFolder!] ?? [],
        _sortBy,
        _ascending,
      );
      playlist = folderVideos.map((v) => v.path).toList();
      startIndex = playlist.indexOf(video.path).clamp(0, playlist.length - 1);
    } else {
      playlist = _displayedVideos.map((v) => v.path).toList();
      startIndex = playlist.indexOf(video.path).clamp(0, playlist.length - 1);
    }

    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AndroidPlayerScreen(
        playlist: playlist,
        startIndex: startIndex,
      ),
    ));
  }

  // معالجة الرجوع بالهاتف: ضغطة واحدة ترجع للخلف، و3 ضغطات في الشاشة الرئيسية تخرج تماماً
  void _handleBackPressed() {
    if (_currentFolder != null) {
      setState(() {
        _currentFolder = null;
        _applySort();
      });
      return;
    }

    _backPressCount++;
    _backPressTimer?.cancel();
    _backPressTimer = Timer(const Duration(seconds: 3), () {
      _backPressCount = 0;
    });

    if (_backPressCount >= 3) {
      SystemNavigator.pop();
    } else {
      final remaining = 3 - _backPressCount;
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.exit_to_app_rounded, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  remaining == 1
                      ? 'اضغط مرة أخيرة للخروج من التطبيق'
                      : 'اضغط $remaining مرات متتالية للخروج من التطبيق',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 2),
          backgroundColor: const Color(0xFF2979FF),
          behavior: SnackBarBehavior.floating,
          elevation: 10,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Colors.white38, width: 1.5),
          ),
          margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 25),
        ),
      );
    }
  }

  void _showAppInfoDialog() {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF161B24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFF2979FF), width: 1.5),
          ),
          title: Row(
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
              const Text(
                'Max Alsaqaf Player',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF2979FF).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF2979FF)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'الرقم التسلسلي للنسخة الأخيرة:',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    SizedBox(height: 4),
                    SelectableText(
                      AndroidHomeScreen.serialNumber,
                      style: TextStyle(
                        color: Color(0xFF2979FF),
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'الإصدار: v${AndroidHomeScreen.appVersion}',
                style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              const Text(
                'تاريخ الإصدار الأخير: 2026-11-08',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 4),
              const Text(
                'تم التخصيص والتطوير بأعلى معايير الأداء والسرعة.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'إغلاق',
                style: TextStyle(color: Color(0xFF2979FF), fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════ نافذة الفرز والتصميم ═══════════════
  void _showSortDialog() {
    ViewMode tempViewMode = _viewMode;
    SortBy tempSortBy = _sortBy;
    bool tempAscending = _ascending;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E222D),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return Directionality(
            textDirection: TextDirection.rtl,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // المقبض العلوي
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // عنوان طريقة العرض والتصميم
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text(
                          'طريقة العرض',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'التصميم',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // أزرار طريقة العرض
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildViewModeButton(
                          mode: ViewMode.grid,
                          label: 'شبكة',
                          icon: Icons.grid_view_rounded,
                          selected: tempViewMode == ViewMode.grid,
                          onTap: () => setModalState(() => tempViewMode = ViewMode.grid),
                        ),
                        _buildViewModeButton(
                          mode: ViewMode.list,
                          label: 'قائمة',
                          icon: Icons.view_agenda_outlined,
                          selected: tempViewMode == ViewMode.list,
                          onTap: () => setModalState(() => tempViewMode = ViewMode.list),
                        ),
                        _buildViewModeButton(
                          mode: ViewMode.files,
                          label: 'ملفات',
                          icon: Icons.description_outlined,
                          selected: tempViewMode == ViewMode.files,
                          onTap: () => setModalState(() => tempViewMode = ViewMode.files),
                        ),
                        _buildViewModeButton(
                          mode: ViewMode.folders,
                          label: 'مجلدات',
                          icon: Icons.folder_outlined,
                          selected: tempViewMode == ViewMode.folders,
                          onTap: () => setModalState(() => tempViewMode = ViewMode.folders),
                        ),
                        _buildViewModeButton(
                          mode: ViewMode.allFolders,
                          label: 'كافة المجلدات',
                          icon: Icons.folder_copy_outlined,
                          selected: tempViewMode == ViewMode.allFolders,
                          onTap: () => setModalState(() => tempViewMode = ViewMode.allFolders),
                        ),
                      ],
                    ),

                    const Divider(color: Colors.white12, height: 32),

                    // عنوان قسم الفرز
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'فرز',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // خيارات الفرز - الصف الأول
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildSortButton(
                          sort: SortBy.duration,
                          label: 'المدة',
                          icon: Icons.smart_display_outlined,
                          selected: tempSortBy == SortBy.duration,
                          onTap: () => setModalState(() => tempSortBy = SortBy.duration),
                        ),
                        _buildSortButton(
                          sort: SortBy.status,
                          label: 'الحالة',
                          icon: Icons.play_circle_outline_rounded,
                          selected: tempSortBy == SortBy.status,
                          onTap: () => setModalState(() => tempSortBy = SortBy.status),
                        ),
                        _buildSortButton(
                          sort: SortBy.watchTime,
                          label: 'وقت المشاهدة',
                          icon: Icons.history_rounded,
                          selected: tempSortBy == SortBy.watchTime,
                          onTap: () => setModalState(() => tempSortBy = SortBy.watchTime),
                        ),
                        _buildSortButton(
                          sort: SortBy.date,
                          label: 'التاريخ',
                          icon: Icons.calendar_today_rounded,
                          selected: tempSortBy == SortBy.date,
                          onTap: () => setModalState(() => tempSortBy = SortBy.date),
                        ),
                        _buildSortButton(
                          sort: SortBy.name,
                          label: 'العنوان',
                          icon: Icons.sort_by_alpha_rounded,
                          selected: tempSortBy == SortBy.name,
                          onTap: () => setModalState(() => tempSortBy = SortBy.name),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // خيارات الفرز - الصف الثاني
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildSortButton(
                          sort: SortBy.type,
                          label: 'النوع',
                          icon: Icons.insert_drive_file_outlined,
                          selected: tempSortBy == SortBy.type,
                          onTap: () => setModalState(() => tempSortBy = SortBy.type),
                        ),
                        _buildSortButton(
                          sort: SortBy.frameRate,
                          label: 'سرعة الإطار',
                          icon: Icons.speed_rounded,
                          selected: tempSortBy == SortBy.frameRate,
                          onTap: () => setModalState(() => tempSortBy = SortBy.frameRate),
                        ),
                        _buildSortButton(
                          sort: SortBy.path,
                          label: 'المسار',
                          icon: Icons.alt_route_rounded,
                          selected: tempSortBy == SortBy.path,
                          onTap: () => setModalState(() => tempSortBy = SortBy.path),
                        ),
                        _buildSortButton(
                          sort: SortBy.resolution,
                          label: 'الدقة',
                          icon: Icons.hd_outlined,
                          selected: tempSortBy == SortBy.resolution,
                          onTap: () => setModalState(() => tempSortBy = SortBy.resolution),
                        ),
                        _buildSortButton(
                          sort: SortBy.size,
                          label: 'الحجم',
                          icon: Icons.sd_card_outlined,
                          selected: tempSortBy == SortBy.size,
                          onTap: () => setModalState(() => tempSortBy = SortBy.size),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // تبديل تصاعدي وتنازلي
                    Container(
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setModalState(() => tempAscending = false),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: !tempAscending ? const Color(0xFF2979FF) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                alignment: Alignment.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      'الأكبر',
                                      style: TextStyle(
                                        color: !tempAscending ? Colors.white : Colors.white60,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      Icons.arrow_downward_rounded,
                                      size: 16,
                                      color: !tempAscending ? Colors.white : Colors.white60,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setModalState(() => tempAscending = true),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: tempAscending ? const Color(0xFF2979FF) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                alignment: Alignment.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 16,
                                      color: tempAscending ? Colors.white : Colors.white60,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'الأصغر',
                                      style: TextStyle(
                                        color: tempAscending ? Colors.white : Colors.white60,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // زري اكتمل وإلغاء
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text(
                            'إلغاء',
                            style: TextStyle(color: Colors.white60, fontSize: 16),
                          ),
                        ),
                        const Text(
                          'SN: ${AndroidHomeScreen.serialNumber}',
                          style: TextStyle(color: Colors.white24, fontSize: 10),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _viewMode = tempViewMode;
                              _sortBy = tempSortBy;
                              _ascending = tempAscending;
                              if (_viewMode == ViewMode.folders || _viewMode == ViewMode.allFolders) {
                                _currentFolder = null;
                              }
                              _applySort();
                            });
                            Navigator.pop(ctx);
                          },
                          child: const Text(
                            'اكتمل',
                            style: TextStyle(
                              color: Color(0xFF2979FF),
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildViewModeButton({
    required ViewMode mode,
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final color = selected ? const Color(0xFF2979FF) : Colors.white60;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFF2979FF).withValues(alpha: 0.15) : Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
              border: selected ? Border.all(color: const Color(0xFF2979FF), width: 1.5) : null,
            ),
            child: Icon(icon, color: color, size: 26),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSortButton({
    required SortBy sort,
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final color = selected ? const Color(0xFF2979FF) : Colors.white60;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 58,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFF2979FF).withValues(alpha: 0.15) : Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
                border: selected ? Border.all(color: const Color(0xFF2979FF), width: 1.5) : null,
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 10,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBackPressed();
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFF0F1218),
          appBar: AppBar(
            backgroundColor: const Color(0xFF161B24),
            elevation: 0,
            leading: _currentFolder != null
                ? IconButton(
                    icon: const Icon(Icons.arrow_forward_ios_rounded, size: 20),
                    onPressed: () {
                      setState(() {
                        _currentFolder = null;
                        _applySort();
                      });
                    },
                  )
                : Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Image.asset(
                      'assets/images/app_logo.png',
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.play_circle_filled,
                        color: Color(0xFFFF0000),
                        size: 28,
                      ),
                    ),
                  ),
            title: Text(
              _currentFolder != null ? p.basename(_currentFolder!) : 'Max Alsaqaf Player',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.info_outline_rounded),
                tooltip: 'معلومات التطبيق والرقم التسلسلي',
                onPressed: _showAppInfoDialog,
              ),
              IconButton(
                icon: const Icon(Icons.sort_rounded),
                tooltip: 'فرز وعرض',
                onPressed: _showSortDialog,
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'تحديث',
                onPressed: _loadVideos,
              ),
            ],
          ),
          body: Stack(
            children: [
              // 1. محتوى القوائم
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.only(right: 22), // مساحة للشريط الجانبي الأزرق في الجانب الأيمن
                  child: _buildBody(),
                ),
              ),

              // 2. الشريط الجانبي الأزرق مع زر المقبض للسحب السريع في الجانب الأيمن
              _buildFastScrollbar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFastScrollbar() {
    return Positioned(
      right: 2,
      top: 10,
      bottom: 10,
      width: 24,
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          final totalHeight = constraints.maxHeight;
          const thumbHeight = 54.0;
          final availableTravel = totalHeight - thumbHeight;
          final topOffset = (_scrollThumbPosition * availableTravel).clamp(0.0, availableTravel);

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (details) {
              _isDraggingThumb = true;
              _scrollWithThumb(details.localPosition.dy, totalHeight, thumbHeight);
            },
            onVerticalDragUpdate: (details) {
              _scrollWithThumb(details.localPosition.dy, totalHeight, thumbHeight);
            },
            onVerticalDragEnd: (details) {
              _isDraggingThumb = false;
            },
            child: Stack(
              children: [
                // خط المسار الجانبي الأزرق
                Positioned(
                  right: 10,
                  top: 0,
                  bottom: 0,
                  width: 3,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF2979FF).withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                // زر مقبض السحب الأزرق التفاعلي في الجانب الأيمن
                Positioned(
                  right: 2,
                  top: topOffset,
                  width: 19,
                  height: thumbHeight,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 100),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2979FF),
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF2979FF).withValues(alpha: 0.6),
                          blurRadius: 6,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white, size: 14),
                        Icon(Icons.drag_handle_rounded, color: Colors.white, size: 12),
                        Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 14),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _scrollWithThumb(double localY, double totalHeight, double thumbHeight) {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    if (maxScroll <= 0) return;

    final travel = totalHeight - thumbHeight;
    final fraction = ((localY - (thumbHeight / 2)) / travel).clamp(0.0, 1.0);
    setState(() => _scrollThumbPosition = fraction);
    _scrollController.jumpTo(fraction * maxScroll);
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Color(0xFF2979FF)),
            SizedBox(height: 16),
            Text('جاري تحميل الفيديوهات...', style: TextStyle(color: Colors.white54)),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.redAccent, size: 64),
            const SizedBox(height: 16),
            Text(_error!, style: const TextStyle(color: Colors.white54)),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _loadVideos,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      );
    }

    if (_allVideos.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.video_library_outlined, color: Colors.white24, size: 80),
            SizedBox(height: 16),
            Text(
              'لا توجد فيديوهات في الجهاز',
              style: TextStyle(color: Colors.white54, fontSize: 18),
            ),
          ],
        ),
      );
    }

    // عرض المجلدات
    if ((_viewMode == ViewMode.folders || _viewMode == ViewMode.allFolders) && _currentFolder == null) {
      return _buildFolderList();
    }

    // عرض الشبكة
    if (_viewMode == ViewMode.grid) {
      return _buildGridView();
    }

    // عرض القائمة أو الملفات
    return _buildListView();
  }

  Widget _buildFolderList() {
    final folderList = _folders.entries.toList();
    folderList.sort((a, b) => p.basename(a.key).toLowerCase().compareTo(p.basename(b.key).toLowerCase()));

    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: folderList.length,
      separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
      itemBuilder: (ctx, i) {
        final folder = folderList[i];
        final folderName = p.basename(folder.key);
        final count = folder.value.length;
        final totalSize = folder.value.fold<int>(0, (sum, v) => sum + v.size);

        Uint8List? thumb;
        if (folder.value.isNotEmpty) {
          thumb = _thumbnailCache[folder.value.first.path];
        }

        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 58,
              height: 58,
              child: thumb != null
                  ? Image.memory(thumb, fit: BoxFit.cover)
                  : Container(
                      color: Colors.white.withValues(alpha: 0.05),
                      child: const Icon(
                        Icons.folder_rounded,
                        color: Color(0xFF2979FF),
                        size: 32,
                      ),
                    ),
            ),
          ),
          title: Text(
            folderName,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
          ),
          subtitle: Text(
            '$count فيديوهات  •  ${_formatSize(totalSize)}',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          trailing: const Icon(Icons.arrow_back_ios_rounded, color: Colors.white24, size: 16),
          onTap: () {
            setState(() {
              _currentFolder = folder.key;
              _applySort();
            });
          },
        );
      },
    );
  }

  Widget _buildGridView() {
    return GridView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(10),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 1.15,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: _displayedVideos.length,
      itemBuilder: (ctx, i) {
        final video = _displayedVideos[i];
        final thumb = _thumbnailCache[video.path];

        return GestureDetector(
          onTap: () => _openVideo(video),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF161B24),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (thumb != null)
                  Image.memory(thumb, fit: BoxFit.cover)
                else
                  Container(
                    color: Colors.white.withValues(alpha: 0.04),
                    child: const Center(
                      child: Icon(Icons.movie_outlined, color: Colors.white24, size: 44),
                    ),
                  ),

                // ظل سفلي
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(8, 24, 8, 8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Colors.black, Colors.transparent],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          video.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Text(
                              video.durationFormatted,
                              style: const TextStyle(color: Colors.white70, fontSize: 10),
                            ),
                            const Spacer(),
                            Text(
                              video.sizeFormatted,
                              style: const TextStyle(color: Colors.white70, fontSize: 10),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                // شارة الوقت أعلى
                if (video.duration.inSeconds > 0)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        video.durationFormatted,
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildListView() {
    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: _displayedVideos.length,
      separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
      itemBuilder: (ctx, i) {
        final video = _displayedVideos[i];
        final thumb = _thumbnailCache[video.path];

        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 76,
              height: 52,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumb != null)
                    Image.memory(thumb, fit: BoxFit.cover)
                  else
                    Container(
                      color: Colors.white.withValues(alpha: 0.05),
                      child: const Icon(Icons.movie_rounded, color: Colors.white24, size: 28),
                    ),
                  if (video.duration.inSeconds > 0)
                    Positioned(
                      bottom: 2,
                      left: 2,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          video.durationFormatted,
                          style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          title: Text(
            video.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
          ),
          subtitle: Text(
            '${video.sizeFormatted}  •  ${video.resolution.isNotEmpty ? video.resolution : video.extension.toUpperCase()}',
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          trailing: const Icon(Icons.play_arrow_rounded, color: Color(0xFF2979FF)),
          onTap: () => _openVideo(video),
        );
      },
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
