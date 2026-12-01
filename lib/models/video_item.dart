/// نموذج بيانات الفيديو
class VideoItem {
  final String path;
  final String name;
  final String folder;
  final int size; // بالبايت
  final DateTime dateModified;
  final Duration duration;
  final int width;
  final int height;
  final String? thumbnailPath;

  VideoItem({
    required this.path,
    required this.name,
    required this.folder,
    this.size = 0,
    DateTime? dateModified,
    this.duration = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.thumbnailPath,
  }) : dateModified = dateModified ?? DateTime.now();

  String get resolution => width > 0 && height > 0 ? '${width}x$height' : '';

  String get sizeFormatted {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String get durationFormatted {
    final h = duration.inHours;
    final m = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String get extension => path.split('.').last.toLowerCase();
}

/// أنواع الفرز المتطابقة مع التصميم
enum SortBy {
  name,       // العنوان
  date,       // التاريخ
  watchTime,  // وقت المشاهدة
  status,     // الحالة
  duration,   // المدة
  type,       // النوع
  frameRate,  // سرعة الإطار
  path,       // المسار
  resolution, // الدقة
  size,       // الحجم
}

/// أنواع طريقة العرض
enum ViewMode {
  grid,       // شبكة
  list,       // قائمة
  files,      // ملفات
  folders,    // مجلدات
  allFolders, // كافة المجلدات
}
