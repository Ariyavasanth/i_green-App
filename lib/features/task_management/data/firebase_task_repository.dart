import 'package:cloud_firestore/cloud_firestore.dart';
import '../domain/task_item.dart';
import '../domain/task_repository.dart';

class FirebaseTaskRepository implements TaskRepository {
  final FirebaseFirestore? _firestore;
  static final List<TaskItem> _fallbackTasks = [];

  FirebaseTaskRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? _getFirestoreSafely();

  static FirebaseFirestore? _getFirestoreSafely() {
    try {
      return FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  CollectionReference<Map<String, dynamic>>? get _tasksRef =>
      _firestore?.collection('tasks');

  Future<String> _resolveEmployeeUuid(String empRef) async {
    final clean = empRef.trim();
    if (clean.isEmpty || _firestore == null) return '';
    try {
      final upper = clean.toUpperCase();
      final byCode = await _firestore
          .collection('employees')
          .where('employee_code', isEqualTo: upper)
          .limit(1)
          .get();
      if (byCode.docs.isNotEmpty) {
        return (byCode.docs.first.data()['employee_uuid'] ?? '').toString().trim();
      }
      final numId = int.tryParse(clean);
      if (numId != null && numId > 0) {
        final byId = await _firestore
            .collection('employees')
            .where('id', isEqualTo: numId)
            .limit(1)
            .get();
        if (byId.docs.isNotEmpty) {
          return (byId.docs.first.data()['employee_uuid'] ?? '').toString().trim();
        }
      }
    } catch (_) {}
    return '';
  }

  @override
  Future<List<TaskItem>> getTasks({
    String? assignedTo,
    String? assignedToUuid,
    String? projectOrOfficeCode,
    String? status,
  }) async {
    final List<TaskItem> result = [];
    final targetUuid = (assignedToUuid ?? '').trim();
    try {
      if (_tasksRef != null) {
        Query<Map<String, dynamic>> query = _tasksRef!;

        if (targetUuid.isNotEmpty) {
          query = query.where('assigned_to_uuid', isEqualTo: targetUuid);
        } else if (assignedTo != null && assignedTo.isNotEmpty && assignedTo != 'All') {
          query = query.where('assigned_to', isEqualTo: assignedTo);
        }
        if (projectOrOfficeCode != null && projectOrOfficeCode.isNotEmpty && projectOrOfficeCode != 'All') {
          query = query.where('project_or_office_code', isEqualTo: projectOrOfficeCode);
        }
        if (status != null && status.isNotEmpty && status != 'All') {
          query = query.where('status', isEqualTo: status);
        }

        final snapshot = await query.get();
        final firestoreTasks = snapshot.docs.map((doc) => TaskItem.fromMap(doc.data())).toList();
        result.addAll(firestoreTasks);

        // Dual-read fallback for historical tasks lacking assigned_to_uuid
        if (targetUuid.isNotEmpty && assignedTo != null && assignedTo.isNotEmpty && assignedTo != 'All') {
          Query<Map<String, dynamic>> legacyQ = _tasksRef!.where('assigned_to', isEqualTo: assignedTo);
          if (projectOrOfficeCode != null && projectOrOfficeCode.isNotEmpty && projectOrOfficeCode != 'All') {
            legacyQ = legacyQ.where('project_or_office_code', isEqualTo: projectOrOfficeCode);
          }
          if (status != null && status.isNotEmpty && status != 'All') {
            legacyQ = legacyQ.where('status', isEqualTo: status);
          }
          final legacySnap = await legacyQ.get();
          for (final doc in legacySnap.docs) {
            final t = TaskItem.fromMap(doc.data());
            if ((t.assignedToUuid.isEmpty || t.assignedToUuid == targetUuid) &&
                !result.any((existing) => existing.id == t.id)) {
              result.add(t);
            }
          }
        }
      }
    } catch (_) {}

    final fallbackFiltered = _filterFallback(
      assignedTo: assignedTo,
      assignedToUuid: targetUuid,
      projectOrOfficeCode: projectOrOfficeCode,
      status: status,
    );

    for (final task in fallbackFiltered) {
      if (!result.any((t) => t.id == task.id)) {
        result.add(task);
      }
    }

    result.sort((a, b) => b.startTime.compareTo(a.startTime));
    return result;
  }

  List<TaskItem> _filterFallback({
    String? assignedTo,
    String? assignedToUuid,
    String? projectOrOfficeCode,
    String? status,
  }) {
    final targetUuid = (assignedToUuid ?? '').trim();
    return _fallbackTasks.where((t) {
      if (targetUuid.isNotEmpty && t.assignedToUuid.isNotEmpty) {
        if (t.assignedToUuid != targetUuid) return false;
      } else if (assignedTo != null && assignedTo.isNotEmpty && assignedTo != 'All' && t.assignedTo != assignedTo) {
        return false;
      }
      if (projectOrOfficeCode != null &&
          projectOrOfficeCode.isNotEmpty &&
          projectOrOfficeCode != 'All' &&
          t.projectOrOfficeCode != projectOrOfficeCode) {
        return false;
      }
      if (status != null && status.isNotEmpty && status != 'All' && t.status != status) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<TaskItem?> getTaskById(String id) async {
    try {
      if (_tasksRef != null) {
        final doc = await _tasksRef!.doc(id).get();
        if (doc.exists && doc.data() != null) {
          return TaskItem.fromMap(doc.data()!);
        }
      }
      return _fallbackTasks.cast<TaskItem?>().firstWhere(
        (t) => t?.id == id,
        orElse: () => null,
      );
    } catch (_) {
      final index = _fallbackTasks.indexWhere((t) => t.id == id);
      return index >= 0 ? _fallbackTasks[index] : null;
    }
  }

  @override
  Future<void> createTask(TaskItem task) async {
    final resolvedToUuid = task.assignedToUuid.isNotEmpty
        ? task.assignedToUuid
        : await _resolveEmployeeUuid(task.assignedTo);
    final enriched = resolvedToUuid.isNotEmpty && task.assignedToUuid.isEmpty
        ? task.copyWith(assignedToUuid: resolvedToUuid)
        : task;
    try {
      if (_tasksRef != null) {
        await _tasksRef!.doc(enriched.id).set(enriched.toMap());
      }
    } catch (_) {}
    _fallbackTasks.removeWhere((t) => t.id == enriched.id);
    _fallbackTasks.insert(0, enriched);
  }

  @override
  Future<void> updateTask(TaskItem task) async {
    final resolvedToUuid = task.assignedToUuid.isNotEmpty
        ? task.assignedToUuid
        : await _resolveEmployeeUuid(task.assignedTo);
    final enriched = resolvedToUuid.isNotEmpty && task.assignedToUuid.isEmpty
        ? task.copyWith(assignedToUuid: resolvedToUuid)
        : task;
    try {
      if (_tasksRef != null) {
        await _tasksRef!.doc(enriched.id).update(enriched.toMap());
      }
    } catch (_) {}
    final index = _fallbackTasks.indexWhere((t) => t.id == enriched.id);
    if (index >= 0) {
      _fallbackTasks[index] = enriched;
    } else {
      _fallbackTasks.insert(0, enriched);
    }
  }

  @override
  Future<void> deleteTask(String id) async {
    try {
      if (_tasksRef != null) {
        await _tasksRef!.doc(id).delete();
      }
    } catch (_) {}
    _fallbackTasks.removeWhere((t) => t.id == id);
  }

  @override
  Future<Map<String, double>> getHoursByProject({
    String? assignedTo,
    String? assignedToUuid,
  }) async {
    final tasks = await getTasks(
      assignedTo: assignedTo,
      assignedToUuid: assignedToUuid,
    );
    final Map<String, double> result = {};
    for (final task in tasks) {
      final code = task.projectOrOfficeCode;
      result[code] = (result[code] ?? 0.0) + task.durationInHours;
    }
    return result;
  }

  @override
  Future<String> getNextTaskCode() async {
    try {
      final tasks = await getTasks();
      int maxNum = 100;
      bool foundAny = false;
      for (final t in tasks) {
        final code = t.projectOrOfficeCode.trim().toUpperCase();
        final match = RegExp(r'PRJ-(\d+)').firstMatch(code);
        if (match != null) {
          foundAny = true;
          final numVal = int.tryParse(match.group(1) ?? '0') ?? 0;
          if (numVal > maxNum) {
            maxNum = numVal;
          }
        }
      }
      if (foundAny || maxNum > 100) {
        return 'PRJ-${maxNum + 1}';
      }
      return 'PRJ-${100 + tasks.length + 1}';
    } catch (_) {
      return 'PRJ-${100 + _fallbackTasks.length + 1}';
    }
  }
}
