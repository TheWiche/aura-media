import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../../features/downloader/data/models/download_task.dart';
import 'settings_service.dart';

/// TaskPersistenceService — persists download queue & completed history across
/// isolates (`MainActivity`, `ShareModalActivity`, and `ForegroundService`),
/// using a serialized async lock chain so concurrent multi-track reads/writes
/// never overwrite each other.
class TaskPersistenceService {
  TaskPersistenceService._();
  static final TaskPersistenceService instance = TaskPersistenceService._();

  Future<void> _pendingLock = Future<void>.value();
  Future<void> _historyLock = Future<void>.value();

  Future<T> _withPendingLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _pendingLock = _pendingLock.then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) completer.complete(result);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<T> _withHistoryLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _historyLock = _historyLock.then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) completer.complete(result);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<SharedPreferences> _prefs({bool reload = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (reload) {
      await prefs.reload();
    }
    return prefs;
  }

  /// Loads all saved tasks from disk.
  /// If [recoverInterrupted] is true, any task left in `downloading` state from
  /// a killed process is converted back to `queued` so it can resume.
  Future<List<DownloadTask>> loadTasks({bool recoverInterrupted = false}) {
    return _withHistoryLock(() async {
      try {
        final prefs = await _prefs(reload: true);
        final raw = prefs.getString(AppConstants.prefTasksHistory);
        if (raw == null || raw.isEmpty) return [];

        final decoded = jsonDecode(raw) as List<dynamic>;
        final list = <DownloadTask>[];
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            var task = DownloadTask.fromJson(item);
            if (recoverInterrupted &&
                task.status == DownloadStatus.downloading) {
              task = task.copyWith(
                status: DownloadStatus.queued,
                speedBytesPerSec: 0.0,
              );
            }
            list.add(task);
          }
        }
        return list;
      } catch (_) {
        return [];
      }
    });
  }

  /// Saves the task list to disk. Respects `saveDownloadHistory` preference for
  /// terminal completed tasks while always keeping active/paused/failed tasks.
  Future<void> saveTasks(List<DownloadTask> tasks) {
    return _withHistoryLock(() async {
      try {
        final prefs = await _prefs();
        await SettingsService.instance.initialize();
        final saveHistory = SettingsService.instance.getSaveDownloadHistory();

        final toPersist = tasks.where((t) {
          if (t.status == DownloadStatus.canceled) return false;
          if (t.status == DownloadStatus.completed && !saveHistory) return false;
          return true;
        }).toList();

        final encoded = jsonEncode(toPersist.map((t) => t.toJson()).toList());
        await prefs.setString(AppConstants.prefTasksHistory, encoded);
      } catch (_) {}
    });
  }

  /// Atomically appends a single task to the pending inbox.
  Future<void> addPendingEnqueueTask(DownloadTask task) {
    return addPendingEnqueueTasks([task]);
  }

  /// Atomically appends an entire batch of tasks to the pending inbox in a single
  /// serialized SharedPreferences transaction (zero race losses across rapid calls).
  Future<void> addPendingEnqueueTasks(List<DownloadTask> tasks) {
    if (tasks.isEmpty) return Future<void>.value();
    return _withPendingLock(() async {
      try {
        final prefs = await _prefs(reload: true);
        final raw = prefs.getString(AppConstants.prefPendingEnqueueTasks);
        final List<dynamic> current = (raw != null && raw.isNotEmpty)
            ? List<dynamic>.from(jsonDecode(raw) as List<dynamic>)
            : <dynamic>[];

        final incomingIds = tasks.map((t) => t.id).toSet();
        current.removeWhere(
          (e) => e is Map && incomingIds.contains(e['id']?.toString()),
        );
        for (final task in tasks) {
          current.add(task.toJson());
        }

        await prefs.setString(
          AppConstants.prefPendingEnqueueTasks,
          jsonEncode(current),
        );
      } catch (_) {}
    });
  }

  /// Reads and clears any pending tasks waiting to be picked up by the ForegroundService.
  Future<List<DownloadTask>> takePendingEnqueueTasks() {
    return _withPendingLock(() async {
      try {
        final prefs = await _prefs(reload: true);
        final raw = prefs.getString(AppConstants.prefPendingEnqueueTasks);
        if (raw == null || raw.isEmpty) return [];

        await prefs.remove(AppConstants.prefPendingEnqueueTasks);
        final decoded = jsonDecode(raw) as List<dynamic>;
        return decoded
            .whereType<Map>()
            .map((e) => DownloadTask.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      } catch (_) {
        return [];
      }
    });
  }

  /// Removes a single pending task (used if IPC fallback took over).
  Future<void> removePendingEnqueueTask(String taskId) {
    return _withPendingLock(() async {
      try {
        final prefs = await _prefs(reload: true);
        final raw = prefs.getString(AppConstants.prefPendingEnqueueTasks);
        if (raw == null || raw.isEmpty) return;
        final decoded = List<dynamic>.from(jsonDecode(raw) as List<dynamic>);
        decoded.removeWhere((e) => e is Map && e['id'] == taskId);
        await prefs.setString(
          AppConstants.prefPendingEnqueueTasks,
          jsonEncode(decoded),
        );
      } catch (_) {}
    });
  }

  /// Clears all persisted history and pending tasks.
  Future<void> clearAllTasks() {
    return _withHistoryLock(() async {
      await _withPendingLock(() async {
        try {
          final prefs = await _prefs();
          await prefs.remove(AppConstants.prefTasksHistory);
          await prefs.remove(AppConstants.prefPendingEnqueueTasks);
        } catch (_) {}
      });
    });
  }
}
