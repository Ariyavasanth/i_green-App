import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import '../domain/clock_entry.dart';
import '../domain/clocking_repository.dart';

class FirebaseClockingRepository implements ClockingRepository {
  final FirebaseFirestore? _firestore;
  static final List<ClockEntry> _fallbackEntries = [];

  FirebaseClockingRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? _getFirestoreSafely();

  static FirebaseFirestore? _getFirestoreSafely() {
    try {
      return FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  CollectionReference<Map<String, dynamic>>? get _clockingRef =>
      _firestore?.collection('time_clockings');

  bool _matchesEmployee(dynamic docEmpId, String? targetEmpId) {
    if (targetEmpId == null || targetEmpId.trim().isEmpty) return true;
    final t = targetEmpId.trim().toLowerCase();
    final docStr = (docEmpId ?? '').toString().trim().toLowerCase();
    if (docStr.isEmpty) return false;
    if (docStr == t) return true;
    final tPrefix = t.replaceAll(RegExp(r'[^a-z]'), '');
    final docPrefix = docStr.replaceAll(RegExp(r'[^a-z]'), '');
    if (tPrefix.isNotEmpty && docPrefix.isNotEmpty && tPrefix != docPrefix) {
      return false;
    }
    final tDigits = t.replaceAll(RegExp(r'\D'), '');
    final docDigits = docStr.replaceAll(RegExp(r'\D'), '');
    if (tDigits.isNotEmpty && tDigits == docDigits) return true;
    return false;
  }

  Future<String> _resolveEmployeeUuid(String empKey) async {
    final clean = empKey.trim();
    if (clean.isEmpty || _firestore == null) return '';
    try {
      final byCode = await _firestore
          .collection('employees')
          .where('employee_code', isEqualTo: clean.toUpperCase())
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

  bool _matchesEmployeeDoc(
    Map<String, dynamic> data,
    String? targetEmpId, {
    String? targetUuid,
  }) {
    final cleanUuid = (targetUuid ?? '').trim();
    final docUuid = (data['employee_uuid'] ?? '').toString().trim();
    if (cleanUuid.isNotEmpty && docUuid.isNotEmpty) {
      return docUuid == cleanUuid;
    }
    final docCode = (data['employee_code'] ?? '').toString().trim();
    if (targetEmpId != null && targetEmpId.trim().isNotEmpty && docCode.isNotEmpty) {
      return _matchesEmployee(docCode, targetEmpId);
    }
    return _matchesEmployee(data['employee_id'], targetEmpId);
  }

  @override
  Future<List<ClockEntry>> getClockEntries({
    String? employeeId,
    String? employeeUuid,
    DateTime? date,
  }) async {
    final List<ClockEntry> result = [];
    final targetUuid = (employeeUuid ?? '').trim();
    try {
      if (_clockingRef != null) {
        final snapshot = await _clockingRef!.get().timeout(const Duration(seconds: 5));
        for (final doc in snapshot.docs) {
          try {
            final data = doc.data();
            if (_matchesEmployeeDoc(data, employeeId, targetUuid: targetUuid)) {
              final map = Map<String, dynamic>.from(data);
              if (!map.containsKey('id') || map['id'] == null || map['id'].toString().isEmpty) {
                map['id'] = doc.id;
              }
              result.add(ClockEntry.fromMap(map));
            }
          } catch (_) {}
        }
      }
    } catch (_) {}

    final fallbackFiltered = _filterFallback(
      employeeId: employeeId,
      employeeUuid: targetUuid,
      date: date,
    );

    for (final entry in fallbackFiltered) {
      if (!result.any((e) => e.id == entry.id)) {
        result.add(entry);
      }
    }

    if (date != null && result.isNotEmpty) {
      final dateStr = DateFormat('yyyy-MM-dd').format(date);
      final filtered = result.where((e) => DateFormat('yyyy-MM-dd').format(e.startTime) == dateStr).toList();
      filtered.sort((a, b) => a.startTime.compareTo(b.startTime));
      return filtered;
    }

    result.sort((a, b) => a.startTime.compareTo(b.startTime));
    return result;
  }

  List<ClockEntry> _filterFallback({
    String? employeeId,
    String? employeeUuid,
    DateTime? date,
  }) {
    final cleanUuid = (employeeUuid ?? '').trim();
    return _fallbackEntries.where((e) {
      if (cleanUuid.isNotEmpty && e.employeeUuid.isNotEmpty) {
        if (e.employeeUuid != cleanUuid) return false;
      } else if (employeeId != null && employeeId.isNotEmpty && !_matchesEmployee(e.employeeId, employeeId)) {
        return false;
      }
      if (date != null) {
        final dateStr = DateFormat('yyyy-MM-dd').format(date);
        if (DateFormat('yyyy-MM-dd').format(e.startTime) != dateStr) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  @override
  Future<ClockEntry?> getActiveEntry(String employeeId, {String? employeeUuid}) async {
    final targetUuid = (employeeUuid ?? '').trim();
    try {
      if (_clockingRef != null) {
        final snapshot = await _clockingRef!.get().timeout(const Duration(seconds: 5));
        for (final doc in snapshot.docs) {
          try {
            final data = doc.data();
            if (_matchesEmployeeDoc(data, employeeId, targetUuid: targetUuid)) {
              final map = Map<String, dynamic>.from(data);
              if (!map.containsKey('id') || map['id'] == null || map['id'].toString().isEmpty) {
                map['id'] = doc.id;
              }
              final entry = ClockEntry.fromMap(map);
              if (entry.isActive) {
                return entry;
              }
            }
          } catch (_) {}
        }
      }
    } catch (_) {}

    final activeFallback = _fallbackEntries.where((e) {
      if (targetUuid.isNotEmpty && e.employeeUuid.isNotEmpty) {
        return e.employeeUuid == targetUuid && e.isActive;
      }
      return _matchesEmployee(e.employeeId, employeeId) && e.isActive;
    }).toList();
    if (activeFallback.isNotEmpty) {
      return activeFallback.last;
    }
    return null;
  }

  @override
  Future<List<ClockEntry>> getAllActiveEntries() async {
    try {
      if (_clockingRef != null) {
        final snapshot = await _clockingRef!.get().timeout(const Duration(seconds: 5));
        final List<ClockEntry> active = [];
        for (final doc in snapshot.docs) {
          try {
            final map = Map<String, dynamic>.from(doc.data());
            if (!map.containsKey('id') || map['id'] == null || map['id'].toString().isEmpty) {
              map['id'] = doc.id;
            }
            final entry = ClockEntry.fromMap(map);
            if (entry.isActive) active.add(entry);
          } catch (_) {}
        }
        return active;
      }
    } catch (_) {}

    return _fallbackEntries.where((e) => e.isActive).toList();
  }

  @override
  Future<void> startClockEntry(ClockEntry entry) async {
    final resolvedUuid = entry.employeeUuid.isNotEmpty
        ? entry.employeeUuid
        : await _resolveEmployeeUuid(entry.employeeId);
    final enriched = resolvedUuid.isNotEmpty && entry.employeeUuid.isEmpty
        ? entry.copyWith(employeeUuid: resolvedUuid)
        : entry;
    await clockOutActiveEntry(
      enriched.employeeId,
      employeeUuid: enriched.employeeUuid,
      time: enriched.startTime,
    );
    try {
      if (_clockingRef != null) {
        await _clockingRef!.doc(enriched.id).set(enriched.toMap()).timeout(const Duration(seconds: 5));
      }
    } catch (_) {}
    _fallbackEntries.removeWhere((e) => e.id == enriched.id);
    _fallbackEntries.add(enriched);
  }

  @override
  Future<void> clockOutActiveEntry(
    String employeeId, {
    String? employeeUuid,
    DateTime? time,
  }) async {
    final targetUuid = (employeeUuid ?? '').trim();
    final clockOutDateTime = time ?? DateTime.now();
    final clockOutTime = clockOutDateTime.toIso8601String();
    try {
      if (_clockingRef != null) {
        final snapshot = await _clockingRef!.get().timeout(const Duration(seconds: 5));
        for (final doc in snapshot.docs) {
          final data = doc.data();
          final endTimeVal = data['end_time'];
          final isNullOrEmpty = endTimeVal == null || endTimeVal.toString().trim().isEmpty;
          if (_matchesEmployeeDoc(data, employeeId, targetUuid: targetUuid) && isNullOrEmpty) {
            await doc.reference.update({'end_time': clockOutTime});
          }
        }
      }
    } catch (_) {}

    for (int i = 0; i < _fallbackEntries.length; i++) {
      final e = _fallbackEntries[i];
      final empMatches = (targetUuid.isNotEmpty && e.employeeUuid.isNotEmpty)
          ? e.employeeUuid == targetUuid
          : _matchesEmployee(e.employeeId, employeeId);
      if (empMatches && e.isActive) {
        _fallbackEntries[i] = e.copyWith(endTime: clockOutDateTime);
      }
    }
  }

  @override
  Future<void> adminClockOutEntry(String id, DateTime endTime) async {
    final clockOutTime = endTime.toIso8601String();
    try {
      if (_clockingRef != null) {
        await _clockingRef!.doc(id).update({'end_time': clockOutTime}).timeout(const Duration(seconds: 5));
      }
    } catch (_) {}

    for (int i = 0; i < _fallbackEntries.length; i++) {
      if (_fallbackEntries[i].id == id) {
        _fallbackEntries[i] = _fallbackEntries[i].copyWith(endTime: endTime);
      }
    }
  }

  @override
  Future<double> getTotalWorkHours(
    String employeeId,
    DateTime date, {
    String? employeeUuid,
  }) async {
    final entries = await getClockEntries(
      employeeId: employeeId,
      employeeUuid: employeeUuid,
      date: date,
    );
    double workHours = 0.0;
    for (final e in entries) {
      if (!e.isBreak) {
        workHours += e.durationInHours;
      }
    }
    return workHours;
  }

  @override
  Future<double> getTotalBreakHours(
    String employeeId,
    DateTime date, {
    String? employeeUuid,
  }) async {
    final entries = await getClockEntries(
      employeeId: employeeId,
      employeeUuid: employeeUuid,
      date: date,
    );
    double breakHours = 0.0;
    for (final e in entries) {
      if (e.isBreak) {
        breakHours += e.durationInHours;
      }
    }
    return breakHours;
  }
}
