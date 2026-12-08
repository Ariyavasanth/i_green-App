import 'package:cloud_firestore/cloud_firestore.dart';
import '../../attendance/domain/attendance_record.dart';
import '../../attendance/domain/attendance_session.dart';
import '../../employee/domain/employee.dart';
import '../domain/attendance_management_repository.dart';
import '../domain/attendance_management_stats.dart';

class _EmployeeStatusSnapshot {
  const _EmployeeStatusSnapshot({
    required this.activeCount,
    required this.activeIds,
    required this.activeCodes,
    required this.inactiveIds,
    required this.inactiveCodes,
  });

  final int activeCount;
  final Set<int> activeIds;
  final Set<String> activeCodes;
  final Set<int> inactiveIds;
  final Set<String> inactiveCodes;

  bool isExcluded({required int employeeId, required String employeeCode}) {
    final code = employeeCode.trim().toUpperCase();
    if (code.isNotEmpty) {
      if (inactiveCodes.contains(code)) return true;
      if (activeCodes.contains(code)) return false;
    }
    if (employeeId > 0) {
      if (inactiveIds.contains(employeeId) && !activeIds.contains(employeeId)) {
        return true;
      }
      if (inactiveIds.contains(employeeId) && code.isEmpty) {
        return true;
      }
    }
    return false;
  }
}

class FirebaseAttendanceManagementRepository implements AttendanceManagementRepository {
  final FirebaseFirestore? _customFirestore;
  final Map<String, AttendanceRecord> _localMemoryCache = {};

  FirebaseAttendanceManagementRepository({FirebaseFirestore? firestore})
      : _customFirestore = firestore;

  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _recordsRef =>
      _firestore.collection('attendance_records');
  CollectionReference<Map<String, dynamic>> get _attemptsRef =>
      _firestore.collection('attendance_attempts');
  CollectionReference<Map<String, dynamic>> get _employeesRef =>
      _firestore.collection('employees');

  static final Map<int, String> _empCodeCache = {};
  static DateTime? _empCodeCacheTime;

  Future<_EmployeeStatusSnapshot> _loadEmployeeStatusSnapshot() async {
    final activeIds = <int>{};
    final activeCodes = <String>{};
    final inactiveIds = <int>{};
    final inactiveCodes = <String>{};
    final seenActiveKeys = <String>{};

    try {
      final snap = await _employeesRef.get();

      // First pass: detect dynamic-prefix employee docs so stale legacy EMP- docs
      // do not override an employee's current status or inflate active counts.
      final hasDynamicPrefix = <String>{};
      for (final doc in snap.docs) {
        final data = doc.data();
        final storedCode = (data['employee_id'] ?? doc.id).toString().trim().toUpperCase();
        if (!storedCode.startsWith('EMP-') && !storedCode.startsWith('CAN-')) {
          final email = (data['email_address'] ?? data['email'] ?? '').toString().trim().toLowerCase();
          final dataId = data['id'] is int
              ? data['id'] as int
              : (int.tryParse(data['id']?.toString() ?? '') ?? 0);
          if (email.isNotEmpty) hasDynamicPrefix.add(email);
          if (dataId > 0) hasDynamicPrefix.add('id_$dataId');
        }
      }

      for (final doc in snap.docs) {
        final data = doc.data();
        final email = (data['email_address'] ?? data['email'] ?? '').toString().trim().toLowerCase();
        final storedCode = (data['employee_id'] ?? '').toString().trim().toUpperCase();
        final docId = doc.id.trim().toUpperCase();
        if (email == 'rahul.sharma@igreen.com' || storedCode == 'EMP-1001' || docId == 'EMP-1001') {
          continue;
        }
        if (storedCode.startsWith('CAN-') || docId.startsWith('CAN-')) {
          continue;
        }

        final statusStr = (data['status'] ?? 'Active').toString().trim();
        if (statusStr.toLowerCase() == 'draft') continue;

        final dataId = data['id'] is int
            ? data['id'] as int
            : (int.tryParse(data['id']?.toString() ?? '') ?? 0);

        final effectiveCode = storedCode.isNotEmpty ? storedCode : docId;
        final isDuplicateEmpDoc = effectiveCode.startsWith('EMP-') &&
            ((email.isNotEmpty && hasDynamicPrefix.contains(email)) ||
                (dataId > 0 && hasDynamicPrefix.contains('id_$dataId')));
        if (isDuplicateEmpDoc) continue;

        String primaryCode = '';
        if (docId.contains('-') && !docId.startsWith('EMP-') && !docId.startsWith('TEMP')) {
          primaryCode = docId;
        } else if (storedCode.isNotEmpty && !storedCode.startsWith('EMP-')) {
          primaryCode = storedCode;
        } else {
          primaryCode = storedCode.isNotEmpty ? storedCode : docId;
        }

        final isInactive = Employee.isStatusInactive(statusStr);
        if (isInactive) {
          if (dataId > 0) inactiveIds.add(dataId);
          if (primaryCode.isNotEmpty) inactiveCodes.add(primaryCode);
          if (storedCode.isNotEmpty) inactiveCodes.add(storedCode);
          if (docId.isNotEmpty) inactiveCodes.add(docId);
        } else {
          if (dataId > 0) activeIds.add(dataId);
          if (primaryCode.isNotEmpty) activeCodes.add(primaryCode);
          if (storedCode.isNotEmpty) activeCodes.add(storedCode);
          if (docId.isNotEmpty) activeCodes.add(docId);

          final uniqueKey = primaryCode.isNotEmpty ? primaryCode : '${dataId}_$email';
          seenActiveKeys.add(uniqueKey);
        }
      }
    } catch (_) {}

    return _EmployeeStatusSnapshot(
      activeCount: seenActiveKeys.length,
      activeIds: activeIds,
      activeCodes: activeCodes,
      inactiveIds: inactiveIds,
      inactiveCodes: inactiveCodes,
    );
  }

  /// Looks up the employee's string code (e.g. 'EMP-002') from Firestore by integer ID.
  /// No employee-specific codes or offsets are hardcoded — always reads from the database.
  Future<String> _resolveEmpCode(int employeeId) async {
    final now = DateTime.now();
    if (_empCodeCache.containsKey(employeeId) &&
        _empCodeCacheTime != null &&
        now.difference(_empCodeCacheTime!).inMinutes < 5) {
      return _empCodeCache[employeeId] ?? '';
    }
    try {
      final snap = await _employeesRef.get();
      _empCodeCache.clear();
      for (final doc in snap.docs) {
        final data = doc.data();
        final dataId = data['id'] is int
            ? data['id'] as int
            : (int.tryParse(data['id']?.toString() ?? '') ?? 0);
        final docId = doc.id.trim().toUpperCase();
        String code = '';
        if (docId.contains('-') && !docId.startsWith('EMP-') && !docId.startsWith('TEMP')) {
          code = docId;
        } else {
          final stored = (data['employee_id'] as String? ?? '').trim().toUpperCase();
          if (stored.isNotEmpty && !stored.startsWith('EMP-')) {
            code = stored;
          } else {
            code = (data['employee_id'] ?? doc.id).toString().trim().toUpperCase();
          }
        }
        if (dataId != 0) _empCodeCache[dataId] = code;
      }
      _empCodeCacheTime = now;
      return _empCodeCache[employeeId] ?? '';
    } catch (_) {}
    return _empCodeCache[employeeId] ?? '';
  }

  String _normalizeDateKey(String dateStr) {
    if (dateStr.trim().isEmpty) return dateStr;
    try {
      final isoDate = DateTime.tryParse(dateStr);
      if (isoDate != null) {
        return '${isoDate.day.toString().padLeft(2, '0')}-${isoDate.month.toString().padLeft(2, '0')}-${isoDate.year}';
      }
      final parts = dateStr.split('-');
      if (parts.length == 3) {
        if (parts[0].length == 4) {
          return '${parts[2].padLeft(2, '0')}-${parts[1].padLeft(2, '0')}-${parts[0]}';
        } else {
          return '${parts[0].padLeft(2, '0')}-${parts[1].padLeft(2, '0')}-${parts[2]}';
        }
      }
    } catch (_) {}
    return dateStr;
  }

  bool _matchesMonthYear(String recordDate, String monthYear) {
    if (recordDate.trim().isEmpty) return true;
    final norm = _normalizeDateKey(recordDate);
    final parts = norm.split('-');
    if (parts.length == 3) {
      final mStr = '${parts[1].padLeft(2, '0')}-${parts[2]}';
      return mStr == monthYear;
    }
    return true;
  }

  bool _matchesStatus(AttendanceRecord record, String? statusFilter) {
    if (statusFilter == null || statusFilter.isEmpty || statusFilter.toLowerCase() == 'all') {
      return true;
    }
    final filter = statusFilter.trim().toLowerCase();
    if (filter == 'on duty' || filter == 'od') {
      return record.status.trim().toLowerCase() == 'on duty' ||
          record.status.trim().toLowerCase() == 'od' ||
          record.notes.toLowerCase().contains('on duty') ||
          record.verificationStatus.toLowerCase().contains('od') ||
          record.checkInVerificationStatus.toLowerCase().contains('od') ||
          record.sessions.any((s) => s.isOd);
    }
    return record.status.trim().toLowerCase() == filter;
  }

  static String _extractDocEmpCode(Map<String, dynamic> data) {
    if (data['employee_code'] != null && data['employee_code'].toString().trim().isNotEmpty) {
      return data['employee_code'].toString().trim().toUpperCase();
    }
    if (data['employee_id'] is String) {
      final rawId = data['employee_id'].toString().trim();
      if (rawId.contains(RegExp(r'[^0-9]'))) {
        return rawId.toUpperCase();
      }
    }
    return '';
  }

  static int _extractDocEmpId(Map<String, dynamic> data) {
    final rawId = data['employee_id'];
    if (rawId is int) return rawId;
    if (rawId is num) return rawId.toInt();
    if (rawId is String) {
      return int.tryParse(rawId) ?? 0;
    }
    return 0;
  }

  @override
  Future<List<AttendanceRecord>> getAllAttendanceRecords({
    int? employeeId,
    String? monthYear,
    String? statusFilter,
  }) async {
    // Resolve the target employee code so we can strictly isolate records
    final String targetEmpCode = employeeId != null ? await _resolveEmpCode(employeeId) : '';
    final empStatus = await _loadEmployeeStatusSnapshot();

    if (employeeId != null &&
        empStatus.isExcluded(employeeId: employeeId, employeeCode: targetEmpCode)) {
      return [];
    }

    List<AttendanceRecord> firestoreRecords = [];
    try {
      final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs = [];
      if (employeeId != null) {
        final idSnap = await _recordsRef.where('employee_id', isEqualTo: employeeId).get();
        docs.addAll(idSnap.docs);
        if (targetEmpCode.isNotEmpty) {
          final codeSnap = await _recordsRef.where('employee_code', isEqualTo: targetEmpCode).get();
          for (final cd in codeSnap.docs) {
            if (!docs.any((d) => d.id == cd.id)) {
              docs.add(cd);
            }
          }
        }
      } else {
        final snap = await _recordsRef.get();
        docs.addAll(snap.docs);
      }

      for (final doc in docs) {
        final data = doc.data();
        if (employeeId != null) {
          final docEmpCode = _extractDocEmpCode(data);
          final docEmpIdNum = _extractDocEmpId(data);

          // Strict isolation: skip records that explicitly belong to a different employee
          if (targetEmpCode.isNotEmpty && docEmpCode.isNotEmpty && docEmpCode != targetEmpCode) {
            continue;
          }

          final matchesEmp = (targetEmpCode.isNotEmpty && docEmpCode == targetEmpCode) ||
              (docEmpIdNum == employeeId && (docEmpCode.isEmpty || targetEmpCode.isEmpty || docEmpCode == targetEmpCode));
          if (!matchesEmp) continue;
        }
        firestoreRecords.add(AttendanceRecord.fromMap(data));
      }
    } catch (_) {}

    final combinedMap = <String, AttendanceRecord>{};
    for (final r in _localMemoryCache.values) {
      if (employeeId != null) {
        final rCode = r.employeeCode.trim().toUpperCase();
        if (targetEmpCode.isNotEmpty && rCode.isNotEmpty && rCode != targetEmpCode) continue;
        if (r.employeeId != employeeId && !(targetEmpCode.isNotEmpty && rCode == targetEmpCode)) continue;
      }
      final norm = _normalizeDateKey(r.date);
      final key = r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm';
      combinedMap[key] = r;
    }
    for (final r in firestoreRecords) {
      final norm = _normalizeDateKey(r.date);
      final key = r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm';
      combinedMap[key] = r;
    }

    var list = combinedMap.values
        .where((r) => !empStatus.isExcluded(employeeId: r.employeeId, employeeCode: r.employeeCode))
        .toList();

    if (monthYear != null && monthYear.isNotEmpty) {
      list = list.where((r) => _matchesMonthYear(r.date, monthYear)).toList();
    }

    if (statusFilter != null && statusFilter.isNotEmpty) {
      list = list.where((r) => _matchesStatus(r, statusFilter)).toList();
    }

    list.sort((a, b) => b.date.compareTo(a.date));
    return list;
  }

  @override
  Stream<List<AttendanceRecord>> watchAllAttendanceRecords({
    int? employeeId,
    String? monthYear,
    String? statusFilter,
  }) async* {
    // Resolve the employee code once before streaming so we never hardcode IDs
    final String targetEmpCode = employeeId != null ? await _resolveEmpCode(employeeId) : '';
    final empStatus = await _loadEmployeeStatusSnapshot();

    if (employeeId != null &&
        empStatus.isExcluded(employeeId: employeeId, employeeCode: targetEmpCode)) {
      yield [];
      return;
    }

    final query = employeeId != null
        ? _recordsRef.where('employee_id', isEqualTo: employeeId)
        : _recordsRef;

    yield* query.snapshots().map((snap) {
      final List<AttendanceRecord> firestoreRecords = [];
      for (final doc in snap.docs) {
        final data = doc.data();
        if (employeeId != null) {
          final docEmpCode = (data['employee_code'] ?? data['employee_id'] ?? '').toString().trim().toUpperCase();
          final docEmpIdRaw = data['employee_id'];
          final docEmpIdNum = docEmpIdRaw is int ? docEmpIdRaw : (int.tryParse(docEmpIdRaw?.toString() ?? '') ?? 0);

          if (targetEmpCode.isNotEmpty && docEmpCode.isNotEmpty && docEmpCode != targetEmpCode) continue;

          final matchesEmp = (targetEmpCode.isNotEmpty && docEmpCode == targetEmpCode) ||
              (docEmpIdNum == employeeId && (docEmpCode.isEmpty || targetEmpCode.isEmpty || docEmpCode == targetEmpCode));
          if (!matchesEmp) continue;
        }
        firestoreRecords.add(AttendanceRecord.fromMap(data));
      }

      final combinedMap = <String, AttendanceRecord>{};
      for (final r in _localMemoryCache.values) {
        if (employeeId != null) {
          final rCode = r.employeeCode.trim().toUpperCase();
          if (targetEmpCode.isNotEmpty && rCode.isNotEmpty && rCode != targetEmpCode) continue;
          if (r.employeeId != employeeId && !(targetEmpCode.isNotEmpty && rCode == targetEmpCode)) continue;
        }
        final norm = _normalizeDateKey(r.date);
        final key = r.employeeUuid.isNotEmpty
            ? 'uuid_${r.employeeUuid}_$norm'
            : (r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm');
        combinedMap[key] = r;
      }
      for (final r in firestoreRecords) {
        final norm = _normalizeDateKey(r.date);
        final key = r.employeeUuid.isNotEmpty
            ? 'uuid_${r.employeeUuid}_$norm'
            : (r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm');
        combinedMap[key] = r;
      }

      var list = combinedMap.values
          .where((r) => !empStatus.isExcluded(employeeId: r.employeeId, employeeCode: r.employeeCode))
          .toList();

      if (monthYear != null && monthYear.isNotEmpty) {
        list = list.where((r) => _matchesMonthYear(r.date, monthYear)).toList();
      }

      if (statusFilter != null && statusFilter.isNotEmpty) {
        list = list.where((r) => _matchesStatus(r, statusFilter)).toList();
      }

      list.sort((a, b) => b.date.compareTo(a.date));
      return list;
    });
  }

  @override
  Future<AttendanceManagementStats> getAttendanceStats({String? date}) async {
    try {
      final now = DateTime.now();
      final defaultDate = '${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}-${now.year}';
      final targetDate = _normalizeDateKey(date ?? defaultDate);

      final empStatus = await _loadEmployeeStatusSnapshot();
      final int totalEmployees = empStatus.activeCount;

      List<AttendanceRecord> firestoreRecords = [];
      try {
        final recordsSnap = await _recordsRef.get();
        firestoreRecords = recordsSnap.docs.map((d) => AttendanceRecord.fromMap(d.data())).toList();
      } catch (_) {}

      final combinedMap = <String, AttendanceRecord>{};
      for (final r in _localMemoryCache.values) {
        if (empStatus.isExcluded(employeeId: r.employeeId, employeeCode: r.employeeCode)) continue;
        final norm = _normalizeDateKey(r.date);
        if (norm == targetDate) {
          final key = r.employeeUuid.isNotEmpty
              ? 'uuid_${r.employeeUuid}_$norm'
              : (r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm');
          combinedMap[key] = r;
        }
      }
      for (final r in firestoreRecords) {
        if (empStatus.isExcluded(employeeId: r.employeeId, employeeCode: r.employeeCode)) continue;
        final norm = _normalizeDateKey(r.date);
        if (norm == targetDate) {
          final key = r.employeeUuid.isNotEmpty
              ? 'uuid_${r.employeeUuid}_$norm'
              : (r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm');
          combinedMap[key] = r;
        }
      }

      final todayRecords = combinedMap.values.toList();

      int present = 0;
      int late = 0;
      int checkedOut = 0;
      double totalHoursSum = 0;
      int hoursCount = 0;

      for (final r in todayRecords) {
        final statusLower = r.status.trim().toLowerCase();
        if (statusLower == 'present') present++;
        if (statusLower == 'late') late++;
        if (statusLower == 'checked out') checkedOut++;
        if (r.totalHours > 0) {
          totalHoursSum += r.totalHours;
          hoursCount++;
        }
      }

      final markedTotal = present + late + checkedOut;
      final absent = (totalEmployees - markedTotal).clamp(0, 9999);
      final avgHours = hoursCount > 0 ? double.parse((totalHoursSum / hoursCount).toStringAsFixed(1)) : 0.0;

      return AttendanceManagementStats(
        totalEmployees: totalEmployees > 0 ? totalEmployees : markedTotal,
        presentToday: present,
        lateToday: late,
        checkedOutToday: checkedOut,
        absentToday: absent,
        onLeaveToday: 0,
        averageWorkHours: avgHours,
      );
    } catch (_) {
      return AttendanceManagementStats.empty();
    }
  }

  @override
  Stream<AttendanceManagementStats> watchAttendanceStats({String? date}) {
    final now = DateTime.now();
    final defaultDate = '${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}-${now.year}';
    final targetDate = _normalizeDateKey(date ?? defaultDate);

    return _recordsRef.snapshots().asyncMap((snap) async {
      final empStatus = await _loadEmployeeStatusSnapshot();
      final int totalEmployees = empStatus.activeCount;

      final firestoreRecords = snap.docs.map((d) => AttendanceRecord.fromMap(d.data())).toList();

      final combinedMap = <String, AttendanceRecord>{};
      for (final r in _localMemoryCache.values) {
        if (empStatus.isExcluded(employeeId: r.employeeId, employeeCode: r.employeeCode)) continue;
        final norm = _normalizeDateKey(r.date);
        if (norm == targetDate) {
          final key = r.employeeUuid.isNotEmpty
              ? 'uuid_${r.employeeUuid}_$norm'
              : (r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm');
          combinedMap[key] = r;
        }
      }
      for (final r in firestoreRecords) {
        if (empStatus.isExcluded(employeeId: r.employeeId, employeeCode: r.employeeCode)) continue;
        final norm = _normalizeDateKey(r.date);
        if (norm == targetDate) {
          final key = r.employeeUuid.isNotEmpty
              ? 'uuid_${r.employeeUuid}_$norm'
              : (r.employeeCode.isNotEmpty ? '${r.employeeCode}_$norm' : '${r.employeeId}_$norm');
          combinedMap[key] = r;
        }
      }

      final todayRecords = combinedMap.values.toList();

      int present = 0;
      int late = 0;
      int checkedOut = 0;
      double totalHoursSum = 0;
      int hoursCount = 0;

      for (final r in todayRecords) {
        final statusLower = r.status.trim().toLowerCase();
        if (statusLower == 'present') present++;
        if (statusLower == 'late') late++;
        if (statusLower == 'checked out') checkedOut++;
        if (r.totalHours > 0) {
          totalHoursSum += r.totalHours;
          hoursCount++;
        }
      }

      final markedTotal = present + late + checkedOut;
      final absent = (totalEmployees - markedTotal).clamp(0, 9999);
      final avgHours = hoursCount > 0 ? double.parse((totalHoursSum / hoursCount).toStringAsFixed(1)) : 0.0;

      return AttendanceManagementStats(
        totalEmployees: totalEmployees > 0 ? totalEmployees : markedTotal,
        presentToday: present,
        lateToday: late,
        checkedOutToday: checkedOut,
        absentToday: absent,
        onLeaveToday: 0,
        averageWorkHours: avgHours,
      );
    });
  }

  @override
  Future<void> saveOrOverrideAttendance(AttendanceRecord record) async {
    final cacheKey = record.employeeCode.isNotEmpty
        ? '${record.employeeCode}_${record.date}'
        : '${record.employeeId}_${record.date}';
    _localMemoryCache[cacheKey] = record;
    try {
      final key = record.employeeCode.isNotEmpty ? record.employeeCode : record.employeeId.toString();
      final docId = '${key}_${record.date.replaceAll('-', '')}';

      double totalHours = record.totalHours;
      List<AttendanceSession> sessions = List.from(record.sessions);

      if (record.effectiveCheckInTime.isNotEmpty && record.checkOutTime.isNotEmpty) {
        try {
          final inMin = _parseTimeToMinutes(record.effectiveCheckInTime);
          final outMin = _parseTimeToMinutes(record.checkOutTime);
          if (inMin != null && outMin != null && outMin >= inMin) {
            totalHours = double.parse(((outMin - inMin) / 60.0).toStringAsFixed(2));
            sessions = [
              AttendanceSession(
                id: sessions.isNotEmpty ? sessions.first.id : 'session_office_1',
                type: sessions.isNotEmpty ? sessions.first.type : 'office',
                checkInTime: record.effectiveCheckInTime,
                checkOutTime: record.checkOutTime,
                durationHours: totalHours,
                durationMinutes: outMin - inMin,
                checkInVerificationStatus: record.effectiveCheckInVerification,
                checkOutVerificationStatus: record.checkOutVerificationStatus.isNotEmpty
                    ? record.checkOutVerificationStatus
                    : record.effectiveCheckInVerification,
                checkInMethod: 'Admin Override',
                checkOutMethod: 'Admin Override',
              ),
            ];
          }
        } catch (_) {}
      } else if (sessions.isNotEmpty) {
        double sum = 0.0;
        for (final s in sessions) {
          if (s.isCompleted) {
            sum += s.effectiveDurationHours;
          }
        }
        totalHours = double.parse(sum.toStringAsFixed(2));
      }

      String status = record.status;
      if (status == 'Missing Check-Out' && record.checkOutTime.isNotEmpty) {
        status = 'Present';
      }

      String resolvedUuid = record.employeeUuid.trim();
      if (resolvedUuid.isEmpty) {
        try {
          QuerySnapshot<Map<String, dynamic>> empSnap;
          if (record.employeeCode.trim().isNotEmpty) {
            empSnap = await _firestore
                .collection('employees')
                .where('employee_code', isEqualTo: record.employeeCode.trim().toUpperCase())
                .limit(1)
                .get();
          } else {
            empSnap = await _firestore
                .collection('employees')
                .where('id', isEqualTo: record.employeeId)
                .limit(1)
                .get();
          }
          if (empSnap.docs.isNotEmpty) {
            resolvedUuid = (empSnap.docs.first.data()['employee_uuid'] ?? '').toString().trim();
          }
        } catch (_) {}
      }

      final toSave = record.copyWith(
        employeeUuid: resolvedUuid,
        time: record.effectiveCheckInTime,
        checkInTime: record.effectiveCheckInTime,
        status: status,
        totalHours: totalHours,
        sessions: sessions,
        markedAt: record.markedAt.isNotEmpty ? record.markedAt : DateTime.now().toIso8601String(),
      );

      _localMemoryCache[cacheKey] = toSave;
      await _recordsRef.doc(docId).set(toSave.toMap(), SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> deleteAttendanceRecord(int employeeId, String date) async {
    final normDate = _normalizeDateKey(date);
    final empCode = await _resolveEmpCode(employeeId);

    // Clear memory cache for both key forms
    _localMemoryCache.remove('${employeeId}_$date');
    _localMemoryCache.remove('${employeeId}_$normDate');
    if (empCode.isNotEmpty) {
      _localMemoryCache.remove('${empCode}_$date');
      _localMemoryCache.remove('${empCode}_$normDate');
    }

    try {
      // Delete code-keyed document (e.g. EMPCODE_20260925)
      if (empCode.isNotEmpty) {
        await _recordsRef.doc('${empCode}_${normDate.replaceAll('-', '')}').delete();
        await _recordsRef.doc('${empCode}_${date.replaceAll('-', '')}').delete();
      }

      // Delete integer-keyed document, but ONLY if it belongs to this employee
      // (to avoid accidentally deleting a different employee's legacy doc)
      final intDocId = '${employeeId}_${normDate.replaceAll('-', '')}';
      final intSnap = await _recordsRef.doc(intDocId).get();
      if (intSnap.exists) {
        final docEmpCode = (intSnap.data()?['employee_code'] ?? intSnap.data()?['employee_id'] ?? '').toString().trim().toUpperCase();
        // Only delete if the document's code matches this employee (or doc has no code)
        if (docEmpCode.isEmpty || empCode.isEmpty || docEmpCode == empCode) {
          await _recordsRef.doc(intDocId).delete();
        }
      }
    } catch (_) {}
  }

  @override
  Future<List<Map<String, dynamic>>> getAuditAttempts({int? employeeId, int limit = 100}) async {
    try {
      final empStatus = await _loadEmployeeStatusSnapshot();
      if (employeeId != null) {
        final code = await _resolveEmpCode(employeeId);
        if (empStatus.isExcluded(employeeId: employeeId, employeeCode: code)) {
          return [];
        }
      }
      Query<Map<String, dynamic>> query = _attemptsRef.orderBy('created_at', descending: true).limit(limit);
      if (employeeId != null) {
        query = _attemptsRef.where('employee_id', isEqualTo: employeeId).limit(limit);
      }
      final snap = await query.get();
      return snap.docs.map((d) => d.data()).where((data) {
        final empIdNum = _extractDocEmpId(data);
        final empCode = _extractDocEmpCode(data);
        return !empStatus.isExcluded(employeeId: empIdNum, employeeCode: empCode);
      }).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> bulkMarkAttendance({
    required List<int> employeeIds,
    required String date,
    required String status,
    required String checkInTime,
  }) async {
    // Resolve employee codes & UUIDs first so we use isolated keys
    final empCodeMap = <int, String>{};
    final empUuidMap = <int, String>{};
    for (final empId in employeeIds) {
      empCodeMap[empId] = await _resolveEmpCode(empId);
      try {
        final code = empCodeMap[empId] ?? '';
        final snap = code.isNotEmpty
            ? await _firestore.collection('employees').where('employee_code', isEqualTo: code).limit(1).get()
            : await _firestore.collection('employees').where('id', isEqualTo: empId).limit(1).get();
        if (snap.docs.isNotEmpty) {
          empUuidMap[empId] = (snap.docs.first.data()['employee_uuid'] ?? '').toString().trim();
        }
      } catch (_) {}
    }

    for (final empId in employeeIds) {
      final empCode = empCodeMap[empId] ?? '';
      final empUuid = empUuidMap[empId] ?? '';
      final rec = AttendanceRecord(
        id: empId * 10000 + DateTime.now().millisecondsSinceEpoch % 10000,
        employeeId: empId,
        employeeUuid: empUuid,
        employeeCode: empCode,
        employeeName: '',
        date: date,
        time: checkInTime,
        checkInTime: checkInTime,
        checkOutTime: '',
        status: status,
        verificationStatus: 'Admin Bulk Mark',
        similarityScore: 1.0,
        markedAt: DateTime.now().toIso8601String(),
      );
      final cacheKey = empUuid.isNotEmpty
          ? 'uuid_${empUuid}_$date'
          : (empCode.isNotEmpty ? '${empCode}_$date' : '${empId}_$date');
      _localMemoryCache[cacheKey] = rec;
    }
    try {
      final batch = _firestore.batch();
      for (final empId in employeeIds) {
        final empCode = empCodeMap[empId] ?? '';
        final empUuid = empUuidMap[empId] ?? '';
        // Use employee code as doc key (isolated), falling back to integer only if code unknown
        final key = empCode.isNotEmpty ? empCode : empId.toString();
        final docId = '${key}_${date.replaceAll('-', '')}';
        final ref = _recordsRef.doc(docId);
        batch.set(
          ref,
          {
            'employee_id': empId,
            if (empUuid.isNotEmpty) 'employee_uuid': empUuid,
            if (empCode.isNotEmpty) 'employee_code': empCode,
            'date': date,
            'time': checkInTime,
            'check_in_time': checkInTime,
            'status': status,
            'verification_status': 'Admin Bulk Mark',
            'similarity_score': 1.0,
            'marked_at': DateTime.now().toIso8601String(),
          },
          SetOptions(merge: true),
        );
      }
      await batch.commit();
    } catch (_) {}
  }

  int? _parseTimeToMinutes(String timeStr) {
    try {
      final clean = timeStr.trim();
      final isPm = clean.toUpperCase().contains('PM');
      final isAm = clean.toUpperCase().contains('AM');
      final rawNumbers = clean.replaceAll(RegExp(r'[^0-9:]'), '').split(':').where((p) => p.trim().isNotEmpty).toList();
      if (rawNumbers.length >= 2) {
        int hour = int.parse(rawNumbers[0]);
        final min = int.parse(rawNumbers[1]);
        if (isPm && hour < 12) hour += 12;
        if (isAm && hour == 12) hour = 0;
        return hour * 60 + min;
      }
    } catch (_) {}
    return null;
  }
}

