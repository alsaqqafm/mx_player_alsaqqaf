import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../models/video_item.dart';

/// خدمة مسح واستعراض الفيديوهات من الجهاز
class MediaScanner {
  static const _supportedExtensions = [
    '.mp4', '.mkv', '.avi', '.mov', '.webm', '.flv', '.wmv', '.m4v',
    '.3gp', '.ts', '.mpg', '.mpeg', '.ogv', '.vob',
  ];

  static const _channel = MethodChannel('max_alsaqaf/media_scanner');

  /// طلب أذونات التخزين والوسائط
  static Future<bool> requestPermissions() async {
    if (!Platform.isAndroid) return true;
    try {
      final bool? granted = await _channel.invokeMethod('requestPermissions');
      return granted ?? false;
    } catch (_) {
      return true;
    }
  }

  /// مسح جميع الفيديوهات عبر MediaStore (أسرع وأدق)
  static Future<List<VideoItem>> scanAllVideos() async {
    if (!Platform.isAndroid) return [];

    try {
      final List<dynamic>? result = await _channel.invokeMethod('scanVideos');
      if (result != null && result.isNotEmpty) {
        return result.map((item) {
          final map = Map<String, dynamic>.from(item);
          final filePath = map['path'] as String? ?? '';
          return VideoItem(
            path: filePath,
            name: map['name'] as String? ?? p.basenameWithoutExtension(filePath),
            folder: map['folder'] as String? ?? p.dirname(filePath),
            size: (map['size'] as num?)?.toInt() ?? 0,
            dateModified: DateTime.fromMillisecondsSinceEpoch(
              (map['date'] as num?)?.toInt() ?? 0,
            ),
            duration: Duration(
              milliseconds: (map['duration'] as num?)?.toInt() ?? 0,
            ),
            width: (map['width'] as num?)?.toInt() ?? 0,
            height: (map['height'] as num?)?.toInt() ?? 0,
          );
        }).where((v) => v.path.isNotEmpty && File(v.path).existsSync()).toList();
      }
    } catch (_) {}

    // Fallback: مسح الملفات يدوياً
    return _scanFilesManually();
  }

  /// طلب صورة مصغرة لفيديو عبر Kotlin الأصلي فائق السرعة
  static Future<Uint8List?> getThumbnail(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      final Uint8List? bytes = await _channel.invokeMethod('getThumbnail', {'path': path});
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// مسح يدوي للملفات من التخزين
  static Future<List<VideoItem>> _scanFilesManually() async {
    final List<VideoItem> videos = [];
    final dirs = <String>[
      '/storage/emulated/0',
      '/storage/emulated/0/DCIM',
      '/storage/emulated/0/Movies',
      '/storage/emulated/0/Download',
      '/sdcard',
    ];

    try {
      final sdCard = Directory('/storage');
      if (sdCard.existsSync()) {
        final entries = sdCard.listSync();
        for (final entry in entries) {
          if (entry is Directory &&
              entry.path != '/storage/emulated' &&
              entry.path != '/storage/self') {
            dirs.add(entry.path);
          }
        }
      }
    } catch (_) {}

    for (final dir in dirs) {
      final d = Directory(dir);
      if (d.existsSync()) {
        await _scanDirectory(d, videos, maxDepth: 5);
      }
    }

    return videos;
  }

  static Future<void> _scanDirectory(
    Directory dir,
    List<VideoItem> results, {
    int maxDepth = 5,
    int currentDepth = 0,
  }) async {
    if (currentDepth >= maxDepth) return;

    try {
      final entities = dir.listSync(followLinks: false);
      for (final entity in entities) {
        if (entity is File) {
          final ext = p.extension(entity.path).toLowerCase();
          if (_supportedExtensions.contains(ext)) {
            final stat = entity.statSync();
            results.add(VideoItem(
              path: entity.path,
              name: p.basenameWithoutExtension(entity.path),
              folder: p.basename(p.dirname(entity.path)),
              size: stat.size,
              dateModified: stat.modified,
            ));
          }
        } else if (entity is Directory) {
          final name = p.basename(entity.path);
          if (!name.startsWith('.') && name != 'Android' && name != 'data') {
            await _scanDirectory(
              entity,
              results,
              maxDepth: maxDepth,
              currentDepth: currentDepth + 1,
            );
          }
        }
      }
    } catch (_) {}
  }

  /// ترتيب الفيديوهات
  static List<VideoItem> sortVideos(
    List<VideoItem> videos,
    SortBy sortBy,
    bool ascending,
  ) {
    final sorted = List<VideoItem>.from(videos);
    sorted.sort((a, b) {
      int cmp;
      switch (sortBy) {
        case SortBy.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case SortBy.date:
          cmp = a.dateModified.compareTo(b.dateModified);
          break;
        case SortBy.duration:
          cmp = a.duration.compareTo(b.duration);
          break;
        case SortBy.size:
          cmp = a.size.compareTo(b.size);
          break;
        case SortBy.resolution:
          cmp = (a.width * a.height).compareTo(b.width * b.height);
          break;
        case SortBy.type:
          cmp = a.extension.compareTo(b.extension);
          break;
        case SortBy.path:
          cmp = a.path.compareTo(b.path);
          break;
        case SortBy.watchTime:
          cmp = a.duration.compareTo(b.duration);
          break;
        case SortBy.status:
          cmp = a.name.compareTo(b.name);
          break;
        case SortBy.frameRate:
          cmp = (a.width * a.height).compareTo(b.width * b.height);
          break;
      }
      return ascending ? cmp : -cmp;
    });
    return sorted;
  }

  /// تجميع الفيديوهات حسب المجلد
  static Map<String, List<VideoItem>> groupByFolder(List<VideoItem> videos) {
    final map = <String, List<VideoItem>>{};
    for (final v in videos) {
      map.putIfAbsent(v.folder, () => []).add(v);
    }
    return map;
  }

  /// الحصول على أشقاء الفيديو في نفس المجلد
  static List<String> getFolderSiblings(String filePath) {
    final dir = p.dirname(filePath);
    try {
      final siblings = Directory(dir)
          .listSync()
          .whereType<File>()
          .where(
            (f) => _supportedExtensions.contains(
              p.extension(f.path).toLowerCase(),
            ),
          )
          .map((f) => f.path)
          .toList()
        ..sort();
      if (siblings.isNotEmpty) return siblings;
    } catch (_) {}
    return [filePath];
  }
}
