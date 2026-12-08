import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import '../domain/attendance_record.dart';
import '../domain/attendance_session.dart';
import '../domain/attendance_settings.dart';
import '../domain/attendance_repository.dart';
import '../../employee/domain/employee.dart';

class FirebaseAttendanceRepository implements AttendanceRepository {
  final FirebaseFirestore _firestore;
  final Map<String, AttendanceRecord> _localMemoryCache = {};

  FirebaseAttendanceRepository({FirebaseFirestore? firestore}) : _firestore = firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _recordsRef => _firestore.collection('attendance_records');
  CollectionReference<Map<String, dynamic>> get _attemptsRef => _firestore.collection('attendance_attempts');
  DocumentReference<Map<String, dynamic>> get _settingsRef => _firestore.collection('attendance_settings').doc('global');

  @override
  Future<AttendanceSettings> getAttendanceSettings() async {
    try {
      final snap = await _settingsRef.get();
      if (!snap.exists || snap.data() == null) return AttendanceSettings.defaults();
      return AttendanceSettings.fromMap(snap.data()!);
    } catch (_) {
      return AttendanceSettings.defaults();
    }
  }

  @override
  Future<void> saveAttendanceSettings(AttendanceSettings settings) async {
    try {
      await _settingsRef.set(settings.toMap(), SetOptions(merge: true));
    } catch (_) {}
  }

  static List<Map<String, dynamic>>? _cachedEmployeeDocs;
  static DateTime? _cachedEmployeeDocsTime;

  static String? _firstNonEmptyString(List<dynamic> candidates) {
    for (final c in candidates) {
      if (c == null) continue;
      final str = c.toString().trim();
      if (str.isNotEmpty) return str;
    }
    return null;
  }

  /// Resolves ONLY a verified actual OD start time from Firestore assignment data.
  /// Never uses planned_start_time, attendance check-in/out times, or hardcoded defaults.
  static String? resolveVerifiedOdStartTime(Map<String, dynamic> assign) {
    final topLevel = _firstNonEmptyString([
      assign['travel_start_time'],
      assign['actual_start_time'],
    ]);
    if (topLevel != null) return topLevel;

    final sites = assign['sites'] as List?;
    if (sites != null && sites.isNotEmpty && sites.first is Map) {
      final firstSite = sites.first as Map;
      final siteStart = _firstNonEmptyString([
        firstSite['travel_start_time'],
        firstSite['reached_time'],
      ]);
      if (siteStart != null) return siteStart;
    }
    return null;
  }

  /// Resolves ONLY a verified actual OD end time from Firestore assignment data.
  static String? resolveVerifiedOdEndTime(Map<String, dynamic> assign) {
    return _firstNonEmptyString([
      assign['office_reached_time'],
      assign['actual_end_time'],
      assign['work_completed_time'],
    ]);
  }

  Future<void> _flagUnverifiedOdAssignmentForReview({
    required AttendanceRecord rec,
    required String normDate,
    required int assignId,
    required String purpose,
    required List<String> missingFields,
  }) async {
    try {
      final reviewDocId = 'od_unverified_start_${rec.employeeId}_${normDate.replaceAll('-', '')}_$assignId';
      await _attemptsRef.doc(reviewDocId).set({
        'employee_id': rec.employeeId,
        'employee_name': rec.employeeName,
        'date': normDate,
        'time': rec.effectiveCheckInTime,
        'verification_status': 'OD Unverified Start Time - Admin Review Required',
        'similarity_score': 0.0,
        'assignment_id': assignId,
        'missing_fields': missingFields,
        'message': 'Skipped auto-creating OD session for assignment #$assignId ($purpose) on $normDate: missing verified ${missingFields.join(", ")}. Flagged for admin review.',
        'created_at': DateTime.now().toIso8601String(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> autoSyncCompletedOdSessions({int? employeeId}) async {
    try {
      final assignmentsSnap = employeeId != null && employeeId > 0
          ? await _firestore.collection('on_duty_assignments').where('employee_id', isEqualTo: employeeId).get()
          : await _firestore.collection('on_duty_assignments').get();
      final allAssignmentsById = <int, Map<String, dynamic>>{};
      final assignmentsByEmpDate = <String, List<Map<String, dynamic>>>{};

      for (final doc in assignmentsSnap.docs) {
        final data = doc.data();
        final status = (data['status'] ?? '').toString().toUpperCase();
        if (status == 'CANCELLED' || status == 'REJECTED') continue;

        final idNum = int.tryParse(doc.id) ?? (data['id'] is int ? data['id'] : (int.tryParse(data['id']?.toString() ?? '') ?? 0));
        if (idNum > 0) {
          allAssignmentsById[idNum] = data;
        }

        final empIdRaw = data['employee_id'];
        final empIdStr = (empIdRaw ?? '').toString().trim();
        final empIdNum = empIdRaw is int ? empIdRaw : (int.tryParse(empIdStr) ?? 0);
        final dateStr = (data['date'] ?? '').toString().trim();
        if (dateStr.isEmpty) continue;
        final normDate = _normalizeDateKey(dateStr);

        if (empIdNum > 0) {
          final key = '${empIdNum}_$normDate';
          assignmentsByEmpDate.putIfAbsent(key, () => []).add(data);
        }
        if (empIdStr.isNotEmpty && empIdStr.contains(RegExp(r'[^0-9]'))) {
          final key = '${empIdStr.toUpperCase()}_$normDate';
          assignmentsByEmpDate.putIfAbsent(key, () => []).add(data);
        }
      }

      if (allAssignmentsById.isEmpty && assignmentsByEmpDate.isEmpty) return;

      final recordsSnap = employeeId != null && employeeId > 0
          ? await _recordsRef.where('employee_id', isEqualTo: employeeId).get()
          : await _recordsRef.get();
      final processedRecordKeys = <String>{};

      for (final doc in recordsSnap.docs) {
        final data = doc.data();
        final docEmpIdNum = _extractDocEmpId(data);
        final docEmpCode = _extractDocEmpCode(data);

        if (employeeId != null && employeeId > 0 && docEmpIdNum != employeeId) continue;

        final recDateStr = (data['date'] ?? '').toString().trim();
        if (recDateStr.isEmpty) continue;
        final normDate = _normalizeDateKey(recDateStr);

        final rec = AttendanceRecord.fromMap(data);
        bool modified = false;
        final updatedSessions = List<AttendanceSession>.from(rec.sessions);

        // Find all OD assignments matching this record
        final matchingAssignments = <Map<String, dynamic>>[];
        final numKey = '${rec.employeeId}_$normDate';
        if (assignmentsByEmpDate.containsKey(numKey)) {
          matchingAssignments.addAll(assignmentsByEmpDate[numKey]!);
        }
        if (rec.employeeCode.isNotEmpty) {
          final codeKey = '${rec.employeeCode.toUpperCase()}_$normDate';
          if (assignmentsByEmpDate.containsKey(codeKey)) {
            for (final a in assignmentsByEmpDate[codeKey]!) {
              if (!matchingAssignments.contains(a)) {
                matchingAssignments.add(a);
              }
            }
          }
        }
        if (docEmpCode.isNotEmpty) {
          final docCodeKey = '${docEmpCode.toUpperCase()}_$normDate';
          if (assignmentsByEmpDate.containsKey(docCodeKey)) {
            for (final a in assignmentsByEmpDate[docCodeKey]!) {
              if (!matchingAssignments.contains(a)) {
                matchingAssignments.add(a);
              }
            }
          }
        }

        // 1. Sync or update existing OD sessions
        for (int i = 0; i < updatedSessions.length; i++) {
          final s = updatedSessions[i];
          if (s.isOd || s.type.toLowerCase() == 'od') {
            Map<String, dynamic>? matchingAssign;
            if (s.assignmentId != null && s.assignmentId! > 0) {
              matchingAssign = allAssignmentsById[s.assignmentId!];
            }
            if (matchingAssign == null && matchingAssignments.isNotEmpty) {
              matchingAssign = matchingAssignments.firstWhere(
                (a) => (a['purpose'] ?? '').toString().trim() == (s.purpose ?? '').trim() ||
                    (a['destination_name'] ?? a['destination'] ?? '').toString().trim() == (s.destination ?? '').trim(),
                orElse: () => matchingAssignments.first,
              );
            }

            if (matchingAssign != null) {
              final assignStatus = (matchingAssign['status'] ?? '').toString().toUpperCase();
              final isCompleted = assignStatus == 'COMPLETED' ||
                  (matchingAssign['office_reached_time'] != null && matchingAssign['office_reached_time'].toString().trim().isNotEmpty);

              if (isCompleted && (s.isActive || s.checkOutTime.trim().isEmpty)) {
                final outTime = resolveVerifiedOdEndTime(matchingAssign);
                if (outTime == null) continue; // Do not fabricate checkout time

                int sessionDurationMinutes = 0;
                double sessionDurationHours = 0.0;
                final inMin = _parseMinutes(s.checkInTime);
                final outMin = _parseMinutes(outTime);
                if (inMin != null && outMin != null && outMin >= inMin) {
                  sessionDurationMinutes = outMin - inMin;
                  sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
                }

                final closedSession = s.copyWith(
                  checkOutTime: outTime,
                  checkOutVerificationStatus: 'OD Completed',
                  checkOutSimilarityScore: 1.0,
                  checkOutMethod: 'OD Auto Sync',
                  durationHours: sessionDurationHours,
                  durationMinutes: sessionDurationMinutes,
                );
                updatedSessions[i] = closedSession;
                modified = true;
              }
            }
          }
        }

        // 2. Sync ONLY completed OD assignments that have verified actual start & end times
        for (final assign in matchingAssignments) {
          final assignId = int.tryParse(assign['id']?.toString() ?? '') ?? 0;
          final assignStatus = (assign['status'] ?? '').toString().toUpperCase();
          if (assignStatus == 'CANCELLED' || assignStatus == 'REJECTED') continue;

          // Never auto-create attendance sessions for unstarted (ASSIGNED) or incomplete OD assignments
          final isCompleted = assignStatus == 'COMPLETED' ||
              (assign['office_reached_time'] != null &&
                  assign['office_reached_time'].toString().trim().isNotEmpty);
          if (!isCompleted) continue;

          final bool alreadyPresent = updatedSessions.any((s) {
            if (assignId > 0 && s.assignmentId == assignId) return true;
            if (s.isOd || s.type.toLowerCase() == 'od') {
              final sPurpose = (s.purpose ?? '').trim().toLowerCase();
              final aPurpose = (assign['purpose'] ?? '').toString().trim().toLowerCase();
              if (sPurpose.isNotEmpty && aPurpose.isNotEmpty && sPurpose == aPurpose) return true;
            }
            return false;
          });

          if (!alreadyPresent) {
            final startTime = resolveVerifiedOdStartTime(assign);
            final outTime = resolveVerifiedOdEndTime(assign);
            final purposeStr = (assign['purpose'] ?? 'On Duty').toString().trim();

            // Do NOT fall back to planned_start_time, rec.checkOutTime, rec.checkInTime, or '08:00 AM'.
            // Flag missing timestamps for admin review instead of creating a synthetic session.
            if (startTime == null || outTime == null) {
              final missing = <String>[
                if (startTime == null) 'actual start time (travel_start_time / actual_start_time)',
                if (outTime == null) 'actual end time (office_reached_time / actual_end_time / work_completed_time)',
              ];
              await _flagUnverifiedOdAssignmentForReview(
                rec: rec,
                normDate: normDate,
                assignId: assignId,
                purpose: purposeStr,
                missingFields: missing,
              );
              continue;
            }

            int sessionDurationMinutes = 0;
            double sessionDurationHours = 0.0;
            final inMin = _parseMinutes(startTime);
            final outMin = _parseMinutes(outTime);
            if (inMin != null && outMin != null && outMin >= inMin) {
              sessionDurationMinutes = outMin - inMin;
              sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
            }

            final destName = (assign['destination_name'] ?? assign['destination'] ?? '').toString().trim();
            final destAddr = (assign['destination_address'] ?? '').toString().trim();

            final newOdSession = AttendanceSession(
              id: 'session_od_${assignId > 0 ? assignId : DateTime.now().millisecondsSinceEpoch}_${updatedSessions.length + 1}',
              type: 'od',
              checkInTime: startTime,
              checkOutTime: outTime,
              checkInVerificationStatus: 'OD Completed',
              checkOutVerificationStatus: 'OD Completed',
              checkInSimilarityScore: 1.0,
              checkOutSimilarityScore: 1.0,
              checkInMethod: 'OD Auto Sync',
              checkOutMethod: 'OD Auto Sync',
              assignmentId: assignId > 0 ? assignId : null,
              purpose: purposeStr,
              destination: destName,
              destinationAddress: destAddr,
              durationHours: sessionDurationHours,
              durationMinutes: sessionDurationMinutes,
              notes: 'On Duty: $purposeStr${destName.isNotEmpty ? " ($destName)" : ""}',
              createdAt: (assign['created_at'] ?? DateTime.now().toIso8601String()).toString(),
            );
            updatedSessions.add(newOdSession);
            modified = true;
          }
        }

        // Deduplicate: If an active office session exists for a time where an office session is already completed, remove the duplicate active session
        final completedOfficeCheckIns = updatedSessions
            .where((s) => s.isOffice && s.isCompleted)
            .map((s) => s.checkInTime.trim())
            .toSet();

        if (completedOfficeCheckIns.isNotEmpty) {
          final lenBefore = updatedSessions.length;
          updatedSessions.removeWhere((s) => s.isOffice && s.isActive && completedOfficeCheckIns.contains(s.checkInTime.trim()));
          if (updatedSessions.length != lenBefore) {
            modified = true;
          }
        }

        if (modified) {
          // Sort chronologically
          updatedSessions.sort((a, b) {
            final aMin = _parseMinutes(a.checkInTime) ?? 0;
            final bMin = _parseMinutes(b.checkInTime) ?? 0;
            return aMin.compareTo(bMin);
          });

          final totalDailyHours = AttendanceRecord.calculateNonOverlappingDurationHours(updatedSessions);

          final hasActiveNow = updatedSessions.any((sess) => sess.isActive);
          final updatedRec = rec.copyWith(
            sessions: updatedSessions,
            totalHours: totalDailyHours > 0 ? totalDailyHours : rec.totalHours,
            checkOutTime: hasActiveNow ? '' : rec.checkOutTime,
            status: hasActiveNow ? 'Present' : rec.status,
          );

          await doc.reference.set(updatedRec.toMap(), SetOptions(merge: true));
          final syncEmpCode = updatedRec.employeeCode.trim().toUpperCase();
          if (syncEmpCode.isNotEmpty) {
            final codeDoc = _recordsRef.doc('${syncEmpCode}_${normDate.replaceAll('-', '')}');
            await codeDoc.set(updatedRec.toMap(), SetOptions(merge: true));
            _localMemoryCache['${syncEmpCode}_$normDate'] = updatedRec;
            _localMemoryCache['${syncEmpCode}_${rec.date}'] = updatedRec;
          }
          final intDoc = _recordsRef.doc('${updatedRec.employeeId}_${normDate.replaceAll('-', '')}');
          await intDoc.set(updatedRec.toMap(), SetOptions(merge: true));
          _localMemoryCache['${rec.employeeId}_$normDate'] = updatedRec;
          _localMemoryCache['${rec.employeeId}_${rec.date}'] = updatedRec;
        }

        processedRecordKeys.add('${rec.employeeId}_$normDate');
        if (rec.employeeCode.isNotEmpty) {
          processedRecordKeys.add('${rec.employeeCode.toUpperCase()}_$normDate');
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> autoResolveMissingCheckOuts({int? employeeId}) async {
    try {
      await autoSyncCompletedOdSessions(employeeId: employeeId);

      final now = DateTime.now();
      final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final snap = employeeId != null && employeeId > 0
          ? await _recordsRef.where('employee_id', isEqualTo: employeeId).get()
          : await _recordsRef.get();
      final settings = await getAttendanceSettings();
      for (final doc in snap.docs) {
        final data = doc.data();
        final docEmpIdRaw = data['employee_id'];
        final docEmpIdNum = docEmpIdRaw is int
            ? docEmpIdRaw
            : (int.tryParse(docEmpIdRaw?.toString() ?? '') ?? 0);

        if (employeeId != null && employeeId > 0 && docEmpIdNum != employeeId) continue;

        final checkOutTime = (data['check_out_time'] ?? '').toString().trim();
        final status = (data['status'] ?? '').toString();
        final recDateStr = (data['date'] ?? '').toString().trim();
        if (recDateStr.isEmpty) continue;
        final normDate = _normalizeDateKey(recDateStr);
        final inTimeStr = (data['check_in_time'] ?? data['time'] ?? '').toString().trim();
        if (normDate == todayStr && checkOutTime.isEmpty && status == 'Missing Check-Out') {
          final empObj = await _getEmployeeById(docEmpIdNum);
          final checkInMins = _parseMinutes(inTimeStr);
          final schedIn = empObj?.inTime.trim() ?? '';
          final schedInMins = schedIn.isNotEmpty ? _parseMinutes(schedIn) : null;
          bool isLate = false;
          if (checkInMins != null && schedInMins != null) {
            isLate = checkInMins > (schedInMins + settings.gracePeriodMinutes);
          }
          await doc.reference.set({'status': isLate ? 'Late' : 'Present'}, SetOptions(merge: true));
          continue;
        }

        if (checkOutTime.isNotEmpty || status == 'Missing Check-Out' || status == 'Absent' || status == 'On Leave' || inTimeStr.isEmpty) {
          continue;
        }

        bool isPastDate = normDate.compareTo(todayStr) < 0;

        if (isPastDate) {
          // If the record was checked in within the last 24 hours (e.g. overnight shift), do NOT mark Missing Check-Out yet.
          bool isRecentOvernight = false;
          try {
            final recDate = DateTime.tryParse(normDate);
            if (recDate != null) {
              final inMins = _parseMinutes(inTimeStr);
              if (inMins != null) {
                final checkInDt = DateTime(recDate.year, recDate.month, recDate.day, inMins ~/ 60, inMins % 60);
                final hoursSinceCheckIn = now.difference(checkInDt).inHours;
                if (hoursSinceCheckIn < 24) {
                  isRecentOvernight = true;
                }
              }
            }
          } catch (_) {}

          if (isRecentOvernight) {
            continue;
          }

          final existingNotes = (data['notes'] ?? '').toString();
          final newNotes = existingNotes.isNotEmpty
              ? (existingNotes.contains('Missing Check-Out') ? existingNotes : '$existingNotes | Missing Check-Out (Requires Correction)')
              : 'Missing Check-Out (Requires Correction)';

          await doc.reference.set({
            'status': 'Missing Check-Out',
            'total_hours': 0.0,
            'notes': newNotes,
          }, SetOptions(merge: true));
        }
      }
    } catch (_) {}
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
  Future<List<AttendanceRecord>> getAttendanceRecords(int employeeId) async {
    final emp = await _getEmployeeById(employeeId);
    final empCode = emp?.employeeId.trim().toUpperCase() ?? '';
    return getAttendanceRecordsForEmployee(
      employeeId: employeeId,
      employeeCode: empCode,
      employeeUuid: emp?.employeeUuid ?? '',
    );
  }

  static bool _isLegacyEmpCodeAlias({
    required String targetCode,
    required String docCode,
    required int targetNumericId,
  }) {
    if (targetCode.isEmpty || docCode.isEmpty) return false;
    // Only alias legacy EMP-XXXX records for primary-org IGT-XXXX employees
    // so distinct organizations sharing a sequence number (e.g. INGT-0001) never collide.
    if (!targetCode.startsWith('IGT-') || !docCode.startsWith('EMP-')) {
      return false;
    }
    final targetDigits =
        int.tryParse(targetCode.replaceAll(RegExp(r'\D'), '')) ?? targetNumericId;
    final docDigits = int.tryParse(docCode.replaceAll(RegExp(r'\D'), '')) ?? 0;
    return targetDigits > 0 && docDigits == targetDigits;
  }

  @override
  Future<List<AttendanceRecord>> getAttendanceRecordsForEmployee({
    required int employeeId,
    required String employeeCode,
    String employeeUuid = '',
  }) async {
    List<AttendanceRecord> firestoreList = [];
    final empCode = employeeCode.trim().toUpperCase();
    final empUuid = employeeUuid.trim();

    // Fire auto-resolve in background without blocking initial screen load
    unawaited(autoResolveMissingCheckOuts(employeeId: employeeId));

    try {
      final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs = [];
      void addUniqueDocs(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> items) {
        for (final cd in items) {
          if (!docs.any((d) => d.id == cd.id)) {
            docs.add(cd);
          }
        }
      }

      if (empUuid.isNotEmpty) {
        final uuidSnap = await _recordsRef.where('employee_uuid', isEqualTo: empUuid).get();
        addUniqueDocs(uuidSnap.docs);
      }

      if (employeeId != 0 || empCode.isNotEmpty) {
        if (employeeId != 0) {
          final idSnap = await _recordsRef.where('employee_id', isEqualTo: employeeId).get();
          addUniqueDocs(idSnap.docs);
        }
        if (empCode.isNotEmpty) {
          final codeSnap = await _recordsRef.where('employee_code', isEqualTo: empCode).get();
          addUniqueDocs(codeSnap.docs);
        }
      } else {
        final allSnap = await _recordsRef.get();
        docs.addAll(allSnap.docs);
      }

      for (final doc in docs) {
        final data = doc.data();
        final docEmpIdNum = _extractDocEmpId(data);
        final docEmpCode = _extractDocEmpCode(data);
        final docEmpUuid = (data['employee_uuid'] ?? '').toString().trim();

        if (empUuid.isNotEmpty && docEmpUuid.isNotEmpty && docEmpUuid == empUuid) {
          firestoreList.add(AttendanceRecord.fromMap(data));
          continue;
        }

        final isLegacyAlias = _isLegacyEmpCodeAlias(
          targetCode: empCode,
          docCode: docEmpCode,
          targetNumericId: employeeId,
        );

        // Strict isolation: skip records explicitly tagged for another employee code
        if (empCode.isNotEmpty &&
            docEmpCode.isNotEmpty &&
            docEmpCode != empCode &&
            !isLegacyAlias) {
          continue;
        }

        final matchesEmp = (empCode.isNotEmpty && (docEmpCode == empCode || isLegacyAlias)) ||
            (employeeId != 0 && docEmpIdNum == employeeId && (docEmpCode.isEmpty || docEmpCode == empCode)) ||
            (employeeId == 0 && empCode.isEmpty);

        if (matchesEmp) {
          firestoreList.add(AttendanceRecord.fromMap(data));
        }
      }
    } catch (_) {}

    final combinedMap = <String, AttendanceRecord>{};
    for (final r in _localMemoryCache.values) {
      final rCode = r.employeeCode.trim().toUpperCase();
      final isLegacyAlias = _isLegacyEmpCodeAlias(
        targetCode: empCode,
        docCode: rCode,
        targetNumericId: employeeId,
      );
      if (empCode.isNotEmpty && rCode.isNotEmpty && rCode != empCode && !isLegacyAlias) {
        continue;
      }
      if ((empCode.isNotEmpty && (rCode == empCode || isLegacyAlias)) ||
          (employeeId != 0 && r.employeeId == employeeId && (rCode.isEmpty || rCode == empCode)) ||
          (employeeId == 0 && empCode.isEmpty)) {
        final key = r.employeeCode.isNotEmpty ? '${r.employeeCode}_${r.date}' : '${r.employeeId}_${r.date}';
        combinedMap[key] = r;
      }
    }
    for (final r in firestoreList) {
      final key = r.employeeCode.isNotEmpty ? '${r.employeeCode}_${r.date}' : '${r.employeeId}_${r.date}';
      combinedMap[key] = r;
    }
    return combinedMap.values.toList();
  }

  @override
  Future<List<AttendanceRecord>> getAllAttendanceRecords() async {
    List<AttendanceRecord> firestoreList = [];
    try {
      final snap = await _recordsRef.get();
      firestoreList = snap.docs.map((d) => AttendanceRecord.fromMap(d.data())).toList();
    } catch (_) {}

    final combinedMap = <String, AttendanceRecord>{};
    for (final r in _localMemoryCache.values) {
      final key = r.employeeCode.isNotEmpty ? '${r.employeeCode}_${r.date}' : '${r.employeeId}_${r.date}';
      combinedMap[key] = r;
    }
    for (final r in firestoreList) {
      final key = r.employeeCode.isNotEmpty ? '${r.employeeCode}_${r.date}' : '${r.employeeId}_${r.date}';
      combinedMap[key] = r;
    }
    return combinedMap.values.toList();
  }

  @override
  Future<AttendanceRecord?> getAttendanceRecordForDate(int employeeId, String date) async {
    final normDate = _normalizeDateKey(date);
    final emp = await _getEmployeeById(employeeId);
    final empCode = emp?.employeeId.trim().toUpperCase() ?? '';

    final dmyDate = () {
      final parts = normDate.split('-');
      if (parts.length == 3 && parts[0].length == 4) {
        return '${parts[2]}-${parts[1]}-${parts[0]}';
      }
      return normDate;
    }();

    // Check memory cache first for immediate synchronous return
    if (empCode.isNotEmpty) {
      final cachedByCode = _localMemoryCache['${empCode}_$date'] ??
          _localMemoryCache['${empCode}_$normDate'] ??
          _localMemoryCache['${empCode}_$dmyDate'] ??
          _localMemoryCache['${empCode}_${normDate.replaceAll('-', '')}'];
      if (cachedByCode != null) return cachedByCode;
    }
    final cachedById = _localMemoryCache['${employeeId}_$date'] ??
        _localMemoryCache['${employeeId}_$normDate'] ??
        _localMemoryCache['${employeeId}_$dmyDate'] ??
        _localMemoryCache['${employeeId}_${normDate.replaceAll('-', '')}'];
    if (cachedById != null &&
        (empCode.isEmpty ||
            cachedById.employeeCode.trim().isEmpty ||
            cachedById.employeeCode.trim().toUpperCase() == empCode)) {
      return cachedById;
    }

    final candidateDocIds = <String>[
      if (empCode.isNotEmpty) ...[
        '${empCode}_${normDate.replaceAll('-', '')}',
        '${empCode}_$normDate',
      ],
      '${employeeId}_${normDate.replaceAll('-', '')}',
      '${employeeId}_$normDate',
    ];

    try {
      final todayNormDate = _normalizeDateKey('${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');

      DocumentSnapshot<Map<String, dynamic>>? recordSnap;
      final snaps = await Future.wait(candidateDocIds.map((cid) => _recordsRef.doc(cid).get()));
      for (final snap in snaps) {
        if (snap.exists && snap.data() != null) {
          final docEmpCode = (snap.data()!['employee_code'] ?? '').toString().trim().toUpperCase();
          if (empCode.isEmpty || docEmpCode.isEmpty || docEmpCode == empCode) {
            recordSnap = snap;
            break;
          }
        }
      }

      if (recordSnap != null && recordSnap.exists && recordSnap.data() != null) {
        final rec = AttendanceRecord.fromMap(recordSnap.data()!);

        if (_isOdRecord(rec) && rec.checkOutTime.trim().isEmpty) {
          final settings = await getAttendanceSettings();
          final empObj = emp ?? await _getEmployeeById(employeeId);
          final checkInMins = _parseMinutes(rec.effectiveCheckInTime);
          final schedIn = empObj?.inTime.trim() ?? '';
          final schedInMins = schedIn.isNotEmpty ? _parseMinutes(schedIn) : null;
          bool isLate = rec.status.toLowerCase() == 'late';
          if (!isLate && checkInMins != null && schedInMins != null) {
            isLate = checkInMins > (schedInMins + settings.gracePeriodMinutes);
          }
          final targetStatus = isLate ? 'Late' : (rec.status.isNotEmpty && rec.status.toLowerCase() != 'absent' ? rec.status : 'Present');
          final updatedRec = rec.copyWith(status: targetStatus);
          if (rec.status != targetStatus) {
            await recordSnap.reference.set({'status': targetStatus}, SetOptions(merge: true));
          }
          if (empCode.isNotEmpty) {
            _localMemoryCache['${empCode}_$normDate'] = updatedRec;
            _localMemoryCache['${empCode}_${rec.date}'] = updatedRec;
          }
          _localMemoryCache['${rec.employeeId}_$normDate'] = updatedRec;
          _localMemoryCache['${rec.employeeId}_${rec.date}'] = updatedRec;
          return updatedRec;
        }

        if (rec.status == 'Missing Check-Out' && rec.checkOutTime.trim().isEmpty && _normalizeDateKey(rec.date) == todayNormDate) {
          final settings = await getAttendanceSettings();
          final empObj = emp ?? await _getEmployeeById(employeeId);
          final checkInMins = _parseMinutes(rec.effectiveCheckInTime);
          final schedIn = empObj?.inTime.trim() ?? '';
          final schedInMins = schedIn.isNotEmpty ? _parseMinutes(schedIn) : null;
          bool isLate = false;
          if (checkInMins != null && schedInMins != null) {
            isLate = checkInMins > (schedInMins + settings.gracePeriodMinutes);
          }
          return rec.copyWith(status: isLate ? 'Late' : 'Present');
        }

        if (empCode.isNotEmpty) {
          _localMemoryCache['${empCode}_$normDate'] = rec;
          _localMemoryCache['${empCode}_${rec.date}'] = rec;
          _localMemoryCache['${empCode}_$date'] = rec;
        }
        _localMemoryCache['${rec.employeeId}_$normDate'] = rec;
        _localMemoryCache['${rec.employeeId}_${rec.date}'] = rec;
        _localMemoryCache['${rec.employeeId}_$date'] = rec;
        return rec;
      }

      // If candidate doc IDs didn't match, query only docs belonging to this employee
      final List<QueryDocumentSnapshot<Map<String, dynamic>>> empDocs = [];
      if (employeeId != 0) {
        final idSnap = await _recordsRef.where('employee_id', isEqualTo: employeeId).get();
        empDocs.addAll(idSnap.docs);
        if (empCode.isNotEmpty) {
          final codeSnap = await _recordsRef.where('employee_code', isEqualTo: empCode).get();
          for (final cd in codeSnap.docs) {
            if (!empDocs.any((d) => d.id == cd.id)) {
              empDocs.add(cd);
            }
          }
        }
      }

      AttendanceRecord? matchedRecord;
      for (final doc in empDocs) {
        final data = doc.data();
        final docEmpIdNum = _extractDocEmpId(data);
        final docEmpCode = _extractDocEmpCode(data);

        // Strict isolation: if document has an explicit string code that belongs to a different employee, skip it!
        if (empCode.isNotEmpty && docEmpCode.isNotEmpty && docEmpCode != empCode) {
          continue;
        }

        final matchesEmp = (empCode.isNotEmpty && docEmpCode == empCode) ||
            (employeeId != 0 && docEmpIdNum == employeeId && (docEmpCode.isEmpty || docEmpCode == empCode)) ||
            (employeeId == 0);

        if (!matchesEmp) continue;

        final docDate = (data['date'] ?? '').toString();
        final normDocDate = _normalizeDateKey(docDate);
        final rec = AttendanceRecord.fromMap(data);

        // Pre-populate local cache for all retrieved records of this employee
        if (docEmpCode.isNotEmpty) {
          _localMemoryCache['${docEmpCode}_$normDocDate'] = rec;
          _localMemoryCache['${docEmpCode}_${rec.date}'] = rec;
          _localMemoryCache['${docEmpCode}_$docDate'] = rec;
        }
        if (docEmpIdNum != 0) {
          _localMemoryCache['${docEmpIdNum}_$normDocDate'] = rec;
          _localMemoryCache['${docEmpIdNum}_${rec.date}'] = rec;
          _localMemoryCache['${docEmpIdNum}_$docDate'] = rec;
        }

        final matchesDate = docDate == date ||
            docDate.replaceAll('-', '') == date.replaceAll('-', '') ||
            normDocDate == normDate ||
            docDate == dmyDate ||
            doc.id.contains(normDate.replaceAll('-', '')) ||
            doc.id.contains(dmyDate);

        if (matchesDate && matchedRecord == null) {
          matchedRecord = rec;
        }
      }

      if (matchedRecord != null) {
        return matchedRecord;
      }
    } catch (_) {}
    if (empCode.isNotEmpty) {
      final cachedByCode = _localMemoryCache['${empCode}_$date'] ??
          _localMemoryCache['${empCode}_$normDate'] ??
          _localMemoryCache['${empCode}_$dmyDate'] ??
          _localMemoryCache['${empCode}_${normDate.replaceAll('-', '')}'];
      if (cachedByCode != null) return cachedByCode;
    }
    return _localMemoryCache['${employeeId}_$date'] ??
        _localMemoryCache['${employeeId}_$normDate'] ??
        _localMemoryCache['${employeeId}_$dmyDate'] ??
        _localMemoryCache['${employeeId}_${normDate.replaceAll('-', '')}'];
  }

  @override
  Future<AttendanceRecord?> getActiveAttendanceRecord(int employeeId) async {
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    final yesterdayStr = DateFormat('yyyy-MM-dd').format(now.subtract(const Duration(days: 1)));

    // 1. Check today's record for an active session
    final todayRec = await getAttendanceRecordForDate(employeeId, todayStr);
    if (todayRec != null) {
      final bool hasActiveSession = todayRec.sessions.any((s) => s.isActive);
      final bool hasLegacyActiveSession = todayRec.sessions.isEmpty &&
          todayRec.effectiveCheckInTime.isNotEmpty &&
          todayRec.checkOutTime.isEmpty;
      if (hasActiveSession || hasLegacyActiveSession) {
        return todayRec;
      }
    }

    // 2. Check yesterday's record (e.g. overnight shift started yesterday)
    final yesterdayRec = await getAttendanceRecordForDate(employeeId, yesterdayStr);
    if (yesterdayRec != null) {
      final bool hasActiveSession = yesterdayRec.sessions.any((s) => s.isActive);
      final bool hasLegacyActiveSession = yesterdayRec.sessions.isEmpty &&
          yesterdayRec.effectiveCheckInTime.isNotEmpty &&
          yesterdayRec.checkOutTime.isEmpty;
      if (hasActiveSession || hasLegacyActiveSession) {
        final inTimeMins = AttendanceSession.parseTimeToMinutes(yesterdayRec.effectiveCheckInTime);
        if (inTimeMins != null) {
          final yesterdayDate = DateTime.tryParse(yesterdayStr) ?? now.subtract(const Duration(days: 1));
          final checkInDt = DateTime(yesterdayDate.year, yesterdayDate.month, yesterdayDate.day, inTimeMins ~/ 60, inTimeMins % 60);
          final diffHours = now.difference(checkInDt).inHours;
          if (diffHours < 28) {
            return yesterdayRec;
          }
        }
      }
    }

    return todayRec;
  }

  @override
  Future<bool> hasAttendanceForDate(int employeeId, String date) async {
    final rec = await getAttendanceRecordForDate(employeeId, date);
    return rec != null;
  }

  double _degreesToRadians(double degrees) => degrees * (pi / 180.0);

  double _distanceInMeters({
    required double startLatitude,
    required double startLongitude,
    required double endLatitude,
    required double endLongitude,
  }) {
    const earthRadius = 6371000.0;
    final dLat = _degreesToRadians(endLatitude - startLatitude);
    final dLon = _degreesToRadians(endLongitude - startLongitude);
    final lat1 = _degreesToRadians(startLatitude);
    final lat2 = _degreesToRadians(endLatitude);
    final a = sin(dLat / 2) * sin(dLat / 2) + sin(dLon / 2) * sin(dLon / 2) * cos(lat1) * cos(lat2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadius * c;
  }

  Future<Map<String, dynamic>> _resolveEffectiveLocation({
    required int employeeId,
    required AttendanceSettings globalSettings,
  }) async {
    try {
      final snap = await _firestore.collection('employees').where('id', isEqualTo: employeeId).limit(1).get();
      if (snap.docs.isNotEmpty) {
        final emp = Employee.fromMap(snap.docs.first.data());
        // 1. Dynamic Site / On-Duty Priority
        if (emp.isDynamicEmployee && (emp.siteLatitude != 0 || emp.siteLongitude != 0)) {
          return {
            'targetLat': emp.siteLatitude,
            'targetLng': emp.siteLongitude,
            'targetRadius': emp.siteAllowedRadiusMeters,
            'requireGps': emp.siteRequireGpsVerification,
            'isSite': true,
            'locationName': 'Assigned Site',
          };
        }

        // 2. Matching Workplace Location Priority
        if (emp.workLocation.trim().isNotEmpty) {
          final matchedLoc = globalSettings.findMatchingLocation(emp.workLocation);
          if (matchedLoc != null && (matchedLoc.latitude != 0 || matchedLoc.longitude != 0)) {
            return {
              'targetLat': matchedLoc.latitude,
              'targetLng': matchedLoc.longitude,
              'targetRadius': matchedLoc.radiusMeters,
              'requireGps': matchedLoc.requireGpsVerification,
              'isSite': false,
              'locationName': matchedLoc.name,
            };
          }
        }
      }
    } catch (_) {}

    // 3. Fallback to global office settings
    return {
      'targetLat': globalSettings.officeLatitude,
      'targetLng': globalSettings.officeLongitude,
      'targetRadius': globalSettings.allowedAttendanceRadiusMeters,
      'requireGps': globalSettings.requireGpsVerification,
      'isSite': false,
      'locationName': 'Office',
    };
  }

  @override
  Future<bool> verifyLocationWithinGeofence({
    required int employeeId,
    required double latitude,
    required double longitude,
  }) async {
    try {
      if (latitude == 0.0 && longitude == 0.0) {
        return false;
      }

      final settings = await getAttendanceSettings();
      final loc = await _resolveEffectiveLocation(employeeId: employeeId, globalSettings: settings);
      final requireGps = loc['requireGps'] as bool? ?? false;
      final targetLat = loc['targetLat'] as double? ?? 0.0;
      final targetLng = loc['targetLng'] as double? ?? 0.0;
      final targetRadius = loc['targetRadius'] as int? ?? 100;

      if (!requireGps || (targetLat == 0.0 && targetLng == 0.0)) {
        return true;
      }

      final distance = _distanceInMeters(
        startLatitude: targetLat,
        startLongitude: targetLng,
        endLatitude: latitude,
        endLongitude: longitude,
      );

      return distance <= targetRadius;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> handleGeofenceExitAutoCheckOut({
    required int employeeId,
    required double currentLatitude,
    required double currentLongitude,
    String? exitTime,
  }) async {
    try {
      final now = DateTime.now();
      final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final existingRecord = await getAttendanceRecordForDate(employeeId, todayStr);
      if (existingRecord == null) return false;

      // If already checked out, do nothing
      if (existingRecord.checkOutTime.trim().isNotEmpty || existingRecord.status == 'Checked Out') {
        return false;
      }

      // If no check-in marked for today, do nothing
      if (existingRecord.effectiveCheckInTime.trim().isEmpty) {
        return false;
      }

      // 1. Check current active session
      final List<AttendanceSession> sessions = existingRecord.sessions;
      final activeSession = sessions.where((s) => s.isActive).firstOrNull;

      // 2. EXEMPTION: Active Time Clocking (Lunch Break, Tea Break, Meeting, etc.)
      final bool isClockingSessionActive = activeSession != null &&
          (activeSession.isLunch ||
           activeSession.isTeaBreak ||
           activeSession.isMeetingOrOther ||
           _isExplicitClockingType(activeSession.type));
      if (isClockingSessionActive) {
        return false; // Active Time Clocking -> Do NOT auto check-out!
      }

      // Also check Firestore collection `time_clockings` for any active ClockEntry for today
      final bool hasActiveClockEntry = await _hasActiveTimeClocking(employeeId, date: todayStr);
      if (hasActiveClockEntry) {
        debugPrint('[AutoCheckOut] Active time clocking (break/task) entry detected for employee $employeeId on $todayStr. Aborting checkout.');
        return false; // Active Clock Entry -> Do NOT auto check-out!
      }

      // 3. EXEMPTION: Active OD Session or Assignment
      if (activeSession != null && activeSession.isOd) {
        debugPrint('[AutoCheckOut] Active session is OD for employee $employeeId. Aborting checkout.');
        return false; // Active OD session -> Do NOT auto check-out!
      }

      // Exemption: OD or attendance session started from Home
      if (activeSession != null &&
          (activeSession.checkInMethod.toLowerCase().contains('home') ||
           activeSession.checkInVerificationStatus.toLowerCase().contains('home') ||
           activeSession.notes.toLowerCase().contains('starts from home'))) {
        debugPrint('[AutoCheckOut] Session started from home for employee $employeeId. Aborting checkout.');
        return false; // Started from Home -> Do NOT auto check-out!
      }

      // Check ongoing On-Duty assignment in Firestore for today
      final bool hasActiveOd = await _hasActiveOdAssignment(employeeId, date: todayStr);
      if (hasActiveOd) {
        debugPrint('[AutoCheckOut] Active OD assignment detected for employee $employeeId on $todayStr. Aborting checkout.');
        return false; // Active OD assignment -> Do NOT auto check-out!
      }

      // 4. Verify that this is an office session (either active session isOffice or legacy check-in)
      final bool isOfficeSession = activeSession == null || activeSession.isOffice;
      if (!isOfficeSession) {
        debugPrint('[AutoCheckOut] Not an office session for employee $employeeId. Aborting checkout.');
        return false;
      }

      // 5. Guard against invalid GPS input
      if (currentLatitude == 0.0 && currentLongitude == 0.0) {
        debugPrint('[AutoCheckOut] Invalid GPS reading (0.0, 0.0) received for employee $employeeId. Aborting checkout.');
        return false;
      }

      // 6. Verify geofence exit against resolved workplace coordinates
      final settings = await getAttendanceSettings();
      final loc = await _resolveEffectiveLocation(employeeId: employeeId, globalSettings: settings);
      final requireGps = loc['requireGps'] as bool? ?? false;
      final targetLat = loc['targetLat'] as double? ?? 0.0;
      final targetLng = loc['targetLng'] as double? ?? 0.0;
      final targetRadius = loc['targetRadius'] as int? ?? 100;

      // If workplace coordinates are unconfigured (0,0) or GPS verification disabled, cannot reliably evaluate exit
      if (!requireGps || (targetLat == 0.0 && targetLng == 0.0)) {
        debugPrint('[AutoCheckOut] Cannot evaluate geofence exit: requireGps=$requireGps, coords=($targetLat, $targetLng). Aborting checkout.');
        return false;
      }

      final distance = _distanceInMeters(
        startLatitude: targetLat,
        startLongitude: targetLng,
        endLatitude: currentLatitude,
        endLongitude: currentLongitude,
      );

      final bool isInside = distance <= targetRadius;
      if (isInside) {
        return false; // Still inside office -> Do NOT auto-checkout
      }

      // 7. Employee has crossed the office radius with NO Time Clocking and NO OD -> Auto Check-Out!
      final time = exitTime ?? DateFormat('hh:mm:ss a').format(now);
      final employee = await _getEmployeeById(employeeId);
      final employeeName = employee?.name ?? existingRecord.employeeName;
      final employeeCode = employee?.employeeId ?? existingRecord.employeeCode;

      // Complete the office session
      final result = await _completeOfficeAttendanceSession(
        employeeId: employeeId,
        employeeName: employeeName,
        employeeCode: employeeCode,
        date: todayStr,
        time: time,
        verificationStatus: 'Auto-Checked Out (Geofence Exit)',
        similarityScore: 1.0,
        currentLatitude: currentLatitude,
        currentLongitude: currentLongitude,
      );

      // Check and append Overtime (OT) note if applicable (past Shift Out Time + 30 mins)
      if (result.allowed) {
        final updatedRecord = await getAttendanceRecordForDate(employeeId, todayStr);
        if (updatedRecord != null) {
          final shiftOut = updatedRecord.scheduledOutTime.trim().isNotEmpty
              ? updatedRecord.scheduledOutTime.trim()
              : (employee?.outTime.trim().isNotEmpty == true
                  ? employee!.outTime.trim()
                  : '07:00 PM');
          final otMins = updatedRecord.calculateOvertimeMinutes(shiftOutTime: shiftOut, bufferMinutes: 30);
          if (otMins > 0) {
            final otFormatted = updatedRecord.formattedOvertimeHours(shiftOutTime: shiftOut, bufferMinutes: 30);
            final minOtSatisfied = updatedRecord.hasMetMinOvertimeThreshold(shiftOutTime: shiftOut, bufferMinutes: 30, minOtMinutes: 60);
            final otTag = minOtSatisfied
                ? 'OT: $otFormatted (1-hr threshold met)'
                : 'OT: $otFormatted (< 1-hr threshold)';

            final newNotes = updatedRecord.notes.isNotEmpty
                ? '${updatedRecord.notes} | $otTag'
                : otTag;

            final finalRec = updatedRecord.copyWith(notes: newNotes);
            final normDate = _normalizeDateKey(todayStr);
            final ymd = normDate.replaceAll('-', '');
            await _saveRecordIsolated(finalRec, ymd);
            _localMemoryCache['${employeeId}_$ymd'] = finalRec;
            _localMemoryCache['${employeeId}_$todayStr'] = finalRec;
            if (employeeCode.isNotEmpty) {
              _localMemoryCache['${employeeCode}_$todayStr'] = finalRec;
            }
          }
        }
      }

      return result.allowed;
    } catch (e, stack) {
      debugPrint('[AutoCheckOut] Error during geofence exit auto-checkout for employee $employeeId: $e\n$stack');
      return false;
    }
  }

  /// Writes an attendance record to its canonical doc ID (`<employeeCode>_<YYYYMMDD>`
  /// or `<employeeUuid>_<YYYYMMDD>`) and only updates legacy `<employeeId>_<YYYYMMDD>`
  /// if no canonical key was present or the existing legacy doc already belongs to this employee.
  Future<void> _saveRecordIsolated(AttendanceRecord record, String ymd) async {
    final code = record.employeeCode.trim().toUpperCase();
    final uuid = record.employeeUuid.trim();
    final primaryId = code.isNotEmpty
        ? '${code}_$ymd'
        : (uuid.isNotEmpty ? '${uuid}_$ymd' : '${record.employeeId}_$ymd');
    final map = record.toMap();

    await _recordsRef.doc(primaryId).set(map, SetOptions(merge: true));

    final legacyId = '${record.employeeId}_$ymd';
    if (record.employeeId > 0 && primaryId != legacyId) {
      final legacySnap = await _recordsRef.doc(legacyId).get();
      if (legacySnap.exists) {
        final data = legacySnap.data() ?? const <String, dynamic>{};
        final legUuid = (data['employee_uuid'] ?? '').toString().trim();
        final legCode = (data['employee_code'] ?? '').toString().trim().toUpperCase();
        final uuidOk = uuid.isEmpty || legUuid.isEmpty || uuid == legUuid;
        final codeOk = code.isEmpty || legCode.isEmpty || code == legCode;
        if (uuidOk && codeOk) {
          await _recordsRef.doc(legacyId).set(map, SetOptions(merge: true));
        }
      }
    }
  }

  bool _matchesEmployeeIdentityDoc(
    Map<String, dynamic> data, {
    required dynamic employeeId,
    required String empUuid,
    required String empCode,
  }) {
    final docUuid = (data['employee_uuid'] ?? '').toString().trim();
    if (empUuid.isNotEmpty && docUuid.isNotEmpty) {
      return empUuid == docUuid;
    }

    final docCode = (data['employee_code'] ?? '').toString().trim().toUpperCase();
    final targetCode = empCode.trim().toUpperCase();
    if (targetCode.isNotEmpty && docCode.isNotEmpty) {
      if (targetCode == docCode) return true;
      final targetPrefix = targetCode.replaceAll(RegExp(r'[^A-Z]'), '');
      final docPrefix = docCode.replaceAll(RegExp(r'[^A-Z]'), '');
      if (targetPrefix.isNotEmpty && docPrefix.isNotEmpty && targetPrefix != docPrefix) {
        return false;
      }
      final targetDigits = targetCode.replaceAll(RegExp(r'\D'), '');
      final docDigits = docCode.replaceAll(RegExp(r'\D'), '');
      return targetDigits.isNotEmpty && targetDigits == docDigits;
    }

    final empStr = employeeId.toString().trim().toLowerCase();
    final docEmpId = (data['employee_id'] ?? '').toString().trim().toLowerCase();
    if (docEmpId.isNotEmpty && docEmpId == empStr) {
      if (targetCode.isNotEmpty && docCode.isEmpty) {
        final docEmpPrefix = docEmpId.replaceAll(RegExp(r'[^a-z]'), '');
        final targetCodePrefix = targetCode.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
        if (docEmpPrefix.isNotEmpty && targetCodePrefix.isNotEmpty && docEmpPrefix != targetCodePrefix) {
          return false;
        }
      }
      return true;
    }

    final docEmpPrefix = docEmpId.replaceAll(RegExp(r'[^a-z]'), '');
    final targetPrefix = (targetCode.isNotEmpty ? targetCode.toLowerCase() : empStr)
        .replaceAll(RegExp(r'[^a-z]'), '');
    if (docEmpPrefix.isNotEmpty && targetPrefix.isNotEmpty && docEmpPrefix != targetPrefix) {
      return false;
    }

    final empDigits = empStr.replaceAll(RegExp(r'\D'), '');
    final docDigits = docEmpId.replaceAll(RegExp(r'\D'), '');
    return empDigits.isNotEmpty && empDigits == docDigits;
  }

  bool _isExplicitClockingType(String type) {
    final t = type.trim().toLowerCase();
    return t.contains('lunch') ||
        t.contains('tea') ||
        t.contains('coffee') ||
        t.contains('break') ||
        t.contains('meeting') ||
        t.contains('task') ||
        t.contains('clocking');
  }

  Future<bool> _hasActiveTimeClocking(dynamic employeeId, {String? date}) async {
    try {
      final emp = await _getEmployeeById(employeeId);
      final empUuid = emp?.employeeUuid.trim() ?? '';
      final empCode = emp?.employeeId.trim().toUpperCase() ?? '';
      final snap = await _firestore.collection('time_clockings').get();
      final now = DateTime.now();
      final todayFormatted = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final targetDate = (date != null && date.trim().isNotEmpty)
          ? _normalizeDateKey(date.trim())
          : _normalizeDateKey(todayFormatted);

      for (final doc in snap.docs) {
        final data = doc.data();
        final matches = _matchesEmployeeIdentityDoc(
          data,
          employeeId: employeeId,
          empUuid: empUuid,
          empCode: empCode,
        );
        if (matches) {
          // Check date: start_time is an ISO8601 string like "2026-10-28T13:00:00"
          final startTimeRaw = (data['start_time'] ?? '').toString().trim();
          if (startTimeRaw.isNotEmpty) {
            final entryDate = startTimeRaw.split('T').first;
            if (_normalizeDateKey(entryDate) != targetDate) {
              continue; // Skip clockings from other dates!
            }
          }
          final endTime = data['end_time'];
          if (endTime == null || endTime.toString().trim().isEmpty) {
            return true;
          }
        }
      }
    } catch (_) {}
    return false;
  }

  Future<bool> _hasActiveOdAssignment(dynamic employeeId, {String? date}) async {
    try {
      final emp = await _getEmployeeById(employeeId);
      final empUuid = emp?.employeeUuid.trim() ?? '';
      final empCode = emp?.employeeId.trim().toUpperCase() ?? '';
      final snap = await _firestore.collection('on_duty_assignments').get();
      final now = DateTime.now();
      final todayFormatted = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final targetDate = (date != null && date.trim().isNotEmpty)
          ? _normalizeDateKey(date.trim())
          : _normalizeDateKey(todayFormatted);

      for (final doc in snap.docs) {
        final data = doc.data();
        final docDate = (data['date'] ?? '').toString().trim();
        if (docDate.isNotEmpty && _normalizeDateKey(docDate) != targetDate) {
          continue; // Skip assignments from other dates!
        }
        final matches = _matchesEmployeeIdentityDoc(
          data,
          employeeId: employeeId,
          empUuid: empUuid,
          empCode: empCode,
        );
        if (matches) {
          final status = (data['status'] ?? '').toString().toUpperCase();
          final isOngoing = status == 'ASSIGNED' ||
              status == 'IN_PROGRESS' ||
              status == 'ACTIVE' ||
              status == 'TRAVELING_TO_DESTINATION' ||
              status == 'REACHED_DESTINATION' ||
              status == 'WORK_COMPLETED' ||
              status == 'RETURNING_TO_OFFICE';
          if (isOngoing) {
            return true;
          }
        }
      }
    } catch (_) {}
    return false;
  }

  @override
  Future<void> startActivitySession({
    required int employeeId,
    required String date,
    required String activityType,
    required String time,
  }) async {
    final normDate = _normalizeDateKey(date);
    final docId = '${employeeId}_${normDate.replaceAll('-', '')}';
    final existingRecord = await getAttendanceRecordForDate(employeeId, date);
    if (existingRecord == null) return;

    List<AttendanceSession> updatedSessions = List<AttendanceSession>.from(existingRecord.sessions);

    // If there's an active session, close it with the current activity start time
    final activeIndex = updatedSessions.indexWhere((s) => s.isActive);
    if (activeIndex != -1) {
      final activeSession = updatedSessions[activeIndex];
      int sessionDurationMinutes = 0;
      double sessionDurationHours = 0.0;
      final inMin = _parseMinutes(activeSession.checkInTime);
      final outMin = _parseMinutes(time);
      if (inMin != null && outMin != null && outMin >= inMin) {
        sessionDurationMinutes = outMin - inMin;
        sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
      }
      updatedSessions[activeIndex] = activeSession.copyWith(
        checkOutTime: time,
        durationHours: sessionDurationHours,
        durationMinutes: sessionDurationMinutes,
      );
    } else if (updatedSessions.isEmpty && existingRecord.checkInTime.isNotEmpty && existingRecord.checkOutTime.isEmpty) {
      // Legacy active session
      int sessionDurationMinutes = 0;
      double sessionDurationHours = 0.0;
      final inMin = _parseMinutes(existingRecord.checkInTime);
      final outMin = _parseMinutes(time);
      if (inMin != null && outMin != null && outMin >= inMin) {
        sessionDurationMinutes = outMin - inMin;
        sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
      }
      updatedSessions.add(AttendanceSession(
        id: 'session_1',
        type: 'office',
        checkInTime: existingRecord.checkInTime,
        checkOutTime: time,
        durationHours: sessionDurationHours,
        durationMinutes: sessionDurationMinutes,
      ));
    }

    // Add new activity session
    final newSessionIndex = updatedSessions.length + 1;
    final sessionUuid = 'session_${DateTime.now().millisecondsSinceEpoch}_$newSessionIndex';
    updatedSessions.add(AttendanceSession(
      id: sessionUuid,
      type: activityType,
      checkInTime: time,
      checkOutTime: '',
      createdAt: DateTime.now().toIso8601String(),
    ));

    final totalDailyHours = AttendanceRecord.calculateNonOverlappingDurationHours(updatedSessions);

    final updatedRecord = existingRecord.copyWith(
      sessions: updatedSessions,
      totalHours: totalDailyHours > 0 ? totalDailyHours : existingRecord.totalHours,
    );

    try {
      await _saveRecordIsolated(updatedRecord, normDate.replaceAll('-', ''));
    } catch (_) {}
    _localMemoryCache['${employeeId}_$date'] = updatedRecord;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRecord;
    if (existingRecord.employeeCode.isNotEmpty) {
      _localMemoryCache['${existingRecord.employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${existingRecord.employeeCode}_$normDate'] = updatedRecord;
    }
  }

  @override
  Future<void> stopActivitySession({
    required int employeeId,
    required String date,
    required String time,
  }) async {
    final normDate = _normalizeDateKey(date);
    final existingRecord = await getAttendanceRecordForDate(employeeId, date);
    if (existingRecord == null) return;

    List<AttendanceSession> updatedSessions = List<AttendanceSession>.from(existingRecord.sessions);

    // If there's an active session, close it
    final activeIndex = updatedSessions.indexWhere((s) => s.isActive);
    if (activeIndex != -1) {
      final activeSession = updatedSessions[activeIndex];
      int sessionDurationMinutes = 0;
      double sessionDurationHours = 0.0;
      final inMin = _parseMinutes(activeSession.checkInTime);
      final outMin = _parseMinutes(time);
      if (inMin != null && outMin != null && outMin >= inMin) {
        sessionDurationMinutes = outMin - inMin;
        sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
      }
      updatedSessions[activeIndex] = activeSession.copyWith(
        checkOutTime: time,
        durationHours: sessionDurationHours,
        durationMinutes: sessionDurationMinutes,
      );
    }

    // Resume regular Office session if employee hasn't checked out for the day
    if (existingRecord.checkOutTime.isEmpty) {
      final newSessionIndex = updatedSessions.length + 1;
      final sessionUuid = 'session_${DateTime.now().millisecondsSinceEpoch}_$newSessionIndex';
      updatedSessions.add(AttendanceSession(
        id: sessionUuid,
        type: 'office',
        checkInTime: time,
        checkOutTime: '',
        createdAt: DateTime.now().toIso8601String(),
      ));
    }

    final totalDailyHours = AttendanceRecord.calculateNonOverlappingDurationHours(updatedSessions);

    final updatedRecord = existingRecord.copyWith(
      sessions: updatedSessions,
      totalHours: totalDailyHours > 0 ? totalDailyHours : existingRecord.totalHours,
    );

    try {
      await _saveRecordIsolated(updatedRecord, normDate.replaceAll('-', ''));
    } catch (_) {}
    _localMemoryCache['${employeeId}_$date'] = updatedRecord;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRecord;
    if (existingRecord.employeeCode.isNotEmpty) {
      _localMemoryCache['${existingRecord.employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${existingRecord.employeeCode}_$normDate'] = updatedRecord;
    }
  }

  @override
  Future<AttendanceVerificationResult> verifyAttendance({
    required int employeeId,
    required String date,
    required String employeeName,
    required String profileImageUrl,
    required String scheduledCheckInTime,
    required double currentLatitude,
    required double currentLongitude,
    bool faceMatched = true,
    double similarityScore = 1.0,
  }) async {
    await autoResolveMissingCheckOuts(employeeId: employeeId);
    final score = similarityScore;
    final now = DateTime.now();
    final time = DateFormat('hh:mm:ss a').format(now);
    final settings = await getAttendanceSettings();
    final loc = await _resolveEffectiveLocation(employeeId: employeeId, globalSettings: settings);
    final targetLat = loc['targetLat'] as double;
    final targetLng = loc['targetLng'] as double;
    final targetRadius = loc['targetRadius'] as int;
    final requireGps = loc['requireGps'] as bool;
    final isSite = loc['isSite'] as bool;
    final distance = _distanceInMeters(
      startLatitude: targetLat,
      startLongitude: targetLng,
      endLatitude: currentLatitude,
      endLongitude: currentLongitude,
    );
    final bool effectiveRequireGps = requireGps && (targetLat != 0 || targetLng != 0);
    final withinRadius = !effectiveRequireGps || distance <= targetRadius;
    final message = !withinRadius
        ? (isSite
            ? 'You are not at your site location. Please go to your site location to check in.'
            : 'You are not at the office. Please go to the office location to check in.')
        : 'Check in successful.';
    final result = AttendanceVerificationResult(
      allowed: withinRadius,
      similarityScore: score,
      verificationStatus: !withinRadius ? 'Outside Radius' : 'Verified',
      message: message,
      capturedImagePath: '',
    );
    await logAttendanceAttempt(employeeId: employeeId, employeeName: employeeName, date: date, time: time, verificationStatus: result.verificationStatus, similarityScore: score, message: result.message);
    if (result.allowed) {
      final employee = await _getEmployeeById(employeeId);
      final isWeeklyOff = _isWeeklyOffDay(employee, date, now);

      String status = 'Present';
      String notes = '';

      final isDynamic = (employee?.isDynamicEmployee ?? false) ||
          (employee?.workScheduleType == 'Flexible Schedule');

      // Block check-in at or after scheduled checkout time for fixed schedule employees
      if (!isDynamic && !isWeeklyOff && employee != null && employee.outTime.trim().isNotEmpty) {
        final outStr = employee.outTime.trim();
        final inStr = employee.inTime.trim();
        final outMins = _parseMinutes(outStr);
        final inMins = inStr.isNotEmpty ? _parseMinutes(inStr) : null;

        if (outMins != null) {
          final normDate = _normalizeDateKey(date);
          DateTime? baseDate;
          try {
            final parts = normDate.split('-');
            if (parts.length == 3) {
              baseDate = DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
            }
          } catch (_) {}

          if (baseDate != null) {
            final isOvernight = inMins != null && outMins <= inMins;
            final shiftEndDt = isOvernight
                ? DateTime(baseDate.year, baseDate.month, baseDate.day + 1, outMins ~/ 60, outMins % 60)
                : DateTime(baseDate.year, baseDate.month, baseDate.day, outMins ~/ 60, outMins % 60);

            if (!now.isBefore(shiftEndDt)) {
              final blockedMessage =
                  'Check-in is blocked: Current time is at or after scheduled checkout time ($outStr).';
              await logAttendanceAttempt(
                employeeId: employeeId,
                employeeName: employeeName,
                date: date,
                time: time,
                verificationStatus: 'Shift Ended',
                similarityScore: score,
                message: blockedMessage,
              );
              return AttendanceVerificationResult(
                allowed: false,
                similarityScore: score,
                verificationStatus: 'Shift Ended',
                message: blockedMessage,
                capturedImagePath: '',
              );
            }
          }
        }
      }
      String schedIn = scheduledCheckInTime.trim().isNotEmpty
          ? scheduledCheckInTime.trim()
          : (employee?.inTime.trim().isNotEmpty == true
              ? employee!.inTime.trim()
              : '');

      final scheduledMinutes =
          schedIn.isNotEmpty ? _parseMinutes(schedIn) : null;

      if (isDynamic || isWeeklyOff || scheduledMinutes == null) {
        status = 'Present';
        notes = isWeeklyOff
            ? 'Weekly off attendance'
            : (isDynamic
                ? 'Flexible schedule'
                : (schedIn.isEmpty
                    ? 'No scheduled timing assigned'
                    : 'Flexible schedule'));
      } else {
        final actualMinutes = now.hour * 60 + now.minute;

        final approvedPermissions = await _getApprovedPermissions(
          employeeId,
          date,
          employeeCode: employee?.employeeId,
        );

        int maxApprovedToMinutes = -1;
        int totalApprovedMins = 0;
        for (final p in approvedPermissions) {
          final toStr = (p['to_time'] ?? '').toString();
          final dur = (p['duration_minutes'] as num?)?.toInt() ?? 0;
          totalApprovedMins += dur;
          final toMins = _parseMinutes(toStr);
          if (toMins != null && toMins > maxApprovedToMinutes) {
            maxApprovedToMinutes = toMins;
          }
        }

        int effectiveAllowedMinutes = scheduledMinutes + settings.gracePeriodMinutes;
        if (maxApprovedToMinutes > 0) {
          if (maxApprovedToMinutes + settings.gracePeriodMinutes > effectiveAllowedMinutes) {
            effectiveAllowedMinutes = maxApprovedToMinutes + settings.gracePeriodMinutes;
          }
        } else if (totalApprovedMins > 0) {
          effectiveAllowedMinutes = scheduledMinutes + totalApprovedMins + settings.gracePeriodMinutes;
        }

        final netUnauthorizedDelay = actualMinutes - effectiveAllowedMinutes;

        if (netUnauthorizedDelay <= 0) {
          status = 'Present';
          notes = (totalApprovedMins > 0 || maxApprovedToMinutes > 0)
              ? 'Present (Authorized Permission)'
              : 'On time';
        } else {
          status = 'Late';
          notes = (totalApprovedMins > 0 || maxApprovedToMinutes > 0)
              ? 'Late = $netUnauthorizedDelay mins unauthorized after permission'
              : 'Late = $netUnauthorizedDelay minutes';
        }
      }

      if (isDynamic) {
        await markAttendance(
          employeeId: employeeId,
          employeeName: employeeName,
          employeeCode: employee?.employeeId ?? '',
          date: date,
          time: time,
          verificationStatus: result.verificationStatus,
          similarityScore: score,
          status: status,
          notes: notes,
        );
      } else {
        final sessionResult = await _startOfficeAttendanceSession(
          employeeId: employeeId,
          employeeName: employeeName,
          employeeCode: employee?.employeeId ?? '',
          date: date,
          time: time,
          verificationStatus: result.verificationStatus,
          similarityScore: score,
          status: status,
          notes: notes,
          currentLatitude: currentLatitude,
          currentLongitude: currentLongitude,
        );
        if (!sessionResult.allowed) {
          return sessionResult;
        }
      }
    }
    return result;
  }

  Future<AttendanceVerificationResult> _startOfficeAttendanceSession({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required String verificationStatus,
    required double similarityScore,
    required String status,
    String notes = '',
    required double currentLatitude,
    required double currentLongitude,
  }) async {
    final normDate = _normalizeDateKey(date);
    final docId = '${employeeId}_${normDate.replaceAll('-', '')}';

    // 1. Fetch existing attendance record for this date
    AttendanceRecord? existingRecord = await getAttendanceRecordForDate(employeeId, date);

    // 2. Check if an active session already exists
    if (existingRecord != null) {
      final bool hasActiveSession = existingRecord.sessions.any((s) => s.isActive);
      final bool hasLegacyActiveSession = existingRecord.sessions.isEmpty &&
          existingRecord.checkInTime.isNotEmpty &&
          existingRecord.checkOutTime.isEmpty;

      if (hasActiveSession || hasLegacyActiveSession) {
        final activeSession = existingRecord.sessions.where((s) => s.isActive).firstOrNull;
        final isOd = activeSession?.isOd ?? false;
        return AttendanceVerificationResult(
          allowed: false,
          similarityScore: similarityScore,
          verificationStatus: isOd ? 'OD Session Active' : 'Already Checked In',
          message: isOd
              ? 'You have an active On-Duty session. Please complete On-Duty before checking in at the office.'
              : 'You already have an active check-in session.',
          capturedImagePath: '',
        );
      }
    }

    // 3. Create the new session
    final newSessionIndex = (existingRecord?.sessions.length ?? 0) + 1;
    final sessionUuid = 'session_${DateTime.now().millisecondsSinceEpoch}_$newSessionIndex';
    final newSession = AttendanceSession(
      id: sessionUuid,
      type: 'office',
      checkInTime: time,
      checkOutTime: '',
      checkInVerificationStatus: verificationStatus,
      checkOutVerificationStatus: '',
      checkInSimilarityScore: similarityScore,
      checkOutSimilarityScore: 0.0,
      checkInLatitude: currentLatitude,
      checkInLongitude: currentLongitude,
      checkInMethod: 'Face + Geofence',
      checkOutMethod: '',
      durationHours: 0.0,
      durationMinutes: 0,
      notes: notes,
      createdAt: DateTime.now().toIso8601String(),
    );

    // 4. Update or create the AttendanceRecord
    List<AttendanceSession> updatedSessions = [];
    if (existingRecord != null) {
      updatedSessions = List<AttendanceSession>.from(existingRecord.sessions);
      if (updatedSessions.isEmpty &&
          existingRecord.checkInTime.isNotEmpty &&
          existingRecord.checkOutTime.isNotEmpty) {
        // Preserve legacy single session
        updatedSessions.add(AttendanceSession(
          id: 'session_legacy_1',
          checkInTime: existingRecord.checkInTime,
          checkOutTime: existingRecord.checkOutTime,
          checkInVerificationStatus: existingRecord.checkInVerificationStatus.isNotEmpty
              ? existingRecord.checkInVerificationStatus
              : existingRecord.verificationStatus,
          checkOutVerificationStatus: existingRecord.checkOutVerificationStatus,
          checkInSimilarityScore: existingRecord.checkInSimilarityScore > 0
              ? existingRecord.checkInSimilarityScore
              : existingRecord.similarityScore,
          checkOutSimilarityScore: existingRecord.checkOutSimilarityScore,
          durationHours: existingRecord.totalHours,
          durationMinutes: (existingRecord.totalHours * 60).round(),
          notes: existingRecord.notes,
          createdAt: existingRecord.markedAt,
        ));
      }
      updatedSessions.add(newSession);
    } else {
      updatedSessions.add(newSession);
    }

    final employee = await _getEmployeeById(employeeCode.isNotEmpty ? employeeCode : employeeId);
    final empUuid = employee?.employeeUuid.trim() ?? '';
    final currentReqHours = (employee?.requiredWorkingHours ?? 0) > 0 ? employee!.requiredWorkingHours : 9.0;
    final currentSchedIn = employee?.inTime.trim() ?? '';
    final currentSchedOut = employee?.outTime.trim() ?? '';

    final AttendanceRecord updatedRecord;
    if (existingRecord != null) {
      updatedRecord = existingRecord.copyWith(
        employeeUuid: empUuid.isNotEmpty ? empUuid : existingRecord.employeeUuid,
        employeeCode: employeeCode.isNotEmpty ? employeeCode : existingRecord.employeeCode,
        employeeName: employeeName.isNotEmpty ? employeeName : existingRecord.employeeName,
        time: existingRecord.time.isNotEmpty ? existingRecord.time : time,
        checkInTime: existingRecord.checkInTime.isNotEmpty ? existingRecord.checkInTime : time,
        checkOutTime: '', // Active office session: reset so previous session checkout does not block this session
        checkOutVerificationStatus: '',
        checkOutSimilarityScore: 0.0,
        status: status,
        verificationStatus: existingRecord.verificationStatus.isNotEmpty
            ? existingRecord.verificationStatus
            : verificationStatus,
        similarityScore: existingRecord.similarityScore > 0
            ? existingRecord.similarityScore
            : similarityScore,
        checkInVerificationStatus: existingRecord.checkInVerificationStatus.isNotEmpty
            ? existingRecord.checkInVerificationStatus
            : verificationStatus,
        checkInSimilarityScore: existingRecord.checkInSimilarityScore > 0
            ? existingRecord.checkInSimilarityScore
            : similarityScore,
        totalHours: existingRecord.totalHours,
        requiredHours: existingRecord.requiredHours > 0 ? existingRecord.requiredHours : currentReqHours,
        scheduledInTime: existingRecord.scheduledInTime.isNotEmpty ? existingRecord.scheduledInTime : currentSchedIn,
        scheduledOutTime: existingRecord.scheduledOutTime.isNotEmpty ? existingRecord.scheduledOutTime : currentSchedOut,
        notes: existingRecord.notes.isNotEmpty ? existingRecord.notes : notes,
        markedAt: existingRecord.markedAt.isNotEmpty
            ? existingRecord.markedAt
            : DateTime.now().toIso8601String(),
        sessions: updatedSessions,
      );
    } else {
      updatedRecord = AttendanceRecord(
        id: employeeId * 10000 + DateTime.now().millisecondsSinceEpoch % 10000,
        employeeId: employeeId,
        employeeUuid: empUuid,
        employeeCode: employeeCode,
        employeeName: employeeName,
        date: normDate,
        time: time,
        checkInTime: time,
        checkOutTime: '',
        status: status,
        verificationStatus: verificationStatus,
        similarityScore: similarityScore,
        checkInVerificationStatus: verificationStatus,
        checkInSimilarityScore: similarityScore,
        totalHours: 0.0,
        requiredHours: currentReqHours,
        scheduledInTime: currentSchedIn,
        scheduledOutTime: currentSchedOut,
        notes: notes,
        markedAt: DateTime.now().toIso8601String(),
        sessions: updatedSessions,
      );
    }

    // 5. Update Firestore first (isolated by employeeCode/employeeUuid), then local cache upon success
    try {
      await _saveRecordIsolated(updatedRecord, normDate.replaceAll('-', ''));
    } catch (_) {
      return AttendanceVerificationResult(
        allowed: false,
        similarityScore: similarityScore,
        verificationStatus: 'Failed',
        message: 'Failed to record check-in. Please try again.',
        capturedImagePath: '',
      );
    }

    _localMemoryCache['${employeeId}_$date'] = updatedRecord;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRecord;
    if (employeeCode.isNotEmpty) {
      _localMemoryCache['${employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${employeeCode}_$normDate'] = updatedRecord;
    }

    return AttendanceVerificationResult(
      allowed: true,
      similarityScore: similarityScore,
      verificationStatus: verificationStatus,
      message: 'Check in successful.',
      capturedImagePath: '',
    );
  }

  @override
  Future<AttendanceVerificationResult> verifyCheckOut({
    required int employeeId,
    required String date,
    required String employeeName,
    required String profileImageUrl,
    required double currentLatitude,
    required double currentLongitude,
    bool faceMatched = true,
    double similarityScore = 1.0,
  }) async {
    final score = similarityScore;
    final now = DateTime.now();
    final time = DateFormat('hh:mm:ss a').format(now);
    final settings = await getAttendanceSettings();
    final loc = await _resolveEffectiveLocation(employeeId: employeeId, globalSettings: settings);
    final targetLat = loc['targetLat'] as double;
    final targetLng = loc['targetLng'] as double;
    final targetRadius = loc['targetRadius'] as int;
    final requireGps = loc['requireGps'] as bool;
    final isSite = loc['isSite'] as bool;
    final distance = _distanceInMeters(
      startLatitude: targetLat,
      startLongitude: targetLng,
      endLatitude: currentLatitude,
      endLongitude: currentLongitude,
    );
    final bool effectiveRequireGps = requireGps && (targetLat != 0 || targetLng != 0);
    final withinRadius = !effectiveRequireGps || distance <= targetRadius;
    final message = !withinRadius
        ? (isSite
            ? 'You are not at your site location. Please go to your site location to check out.'
            : 'You are not at the office. Please go to the office location to check out.')
        : 'Check out successful.';
    final result = AttendanceVerificationResult(
      allowed: withinRadius,
      similarityScore: score,
      verificationStatus: !withinRadius ? 'Outside Radius' : 'Verified',
      message: message,
      capturedImagePath: '',
    );
    await logAttendanceAttempt(employeeId: employeeId, employeeName: employeeName, date: date, time: time, verificationStatus: 'CheckOut ${result.verificationStatus}', similarityScore: score, message: result.message);
    if (result.allowed) {
      final employee = await _getEmployeeById(employeeId);

      final isDynamic = employee?.isDynamicEmployee ?? false;

      if (isDynamic) {
        await checkOut(
          employeeId: employeeId,
          date: date,
          checkOutTime: time,
          verificationStatus: result.verificationStatus,
          similarityScore: score,
        );
      } else {
        final sessionResult = await _completeOfficeAttendanceSession(
          employeeId: employeeId,
          employeeName: employeeName,
          employeeCode: employee?.employeeId ?? '',
          date: date,
          time: time,
          verificationStatus: result.verificationStatus,
          similarityScore: score,
          currentLatitude: currentLatitude,
          currentLongitude: currentLongitude,
        );
        if (!sessionResult.allowed) {
          return sessionResult;
        }
      }
    }
    return result;
  }

  Future<AttendanceVerificationResult> _completeOfficeAttendanceSession({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required String verificationStatus,
    required double similarityScore,
    double? currentLatitude,
    double? currentLongitude,
  }) async {
    final normDate = _normalizeDateKey(date);
    final docId = '${employeeId}_${normDate.replaceAll('-', '')}';

    // 1. Fetch existing attendance record for this date (or active session from yesterday)
    AttendanceRecord? existingRecord = await getAttendanceRecordForDate(employeeId, date);
    if (existingRecord == null || (!existingRecord.sessions.any((s) => s.isActive) && !(existingRecord.sessions.isEmpty && existingRecord.checkInTime.isNotEmpty && existingRecord.checkOutTime.isEmpty))) {
      final activeRec = await getActiveAttendanceRecord(employeeId);
      if (activeRec != null) {
        existingRecord = activeRec;
      }
    }

    if (existingRecord == null) {
      return AttendanceVerificationResult(
        allowed: false,
        similarityScore: similarityScore,
        verificationStatus: 'No Active Session',
        message: 'No active check-in session found.',
        capturedImagePath: '',
      );
    }

    // 2. Locate the active session
    List<AttendanceSession> updatedSessions = List<AttendanceSession>.from(existingRecord.sessions);
    int activeIndex = updatedSessions.indexWhere((s) => s.isActive);

    // Backward compatibility for legacy records with checkInTime but no sessions array
    if (activeIndex == -1 &&
        updatedSessions.isEmpty &&
        existingRecord.checkInTime.isNotEmpty &&
        existingRecord.checkOutTime.isEmpty) {
      final legacySession = AttendanceSession(
        id: 'session_legacy_1',
        checkInTime: existingRecord.checkInTime,
        checkOutTime: '',
        checkInVerificationStatus: existingRecord.checkInVerificationStatus.isNotEmpty
            ? existingRecord.checkInVerificationStatus
            : existingRecord.verificationStatus,
        checkOutVerificationStatus: '',
        checkInSimilarityScore: existingRecord.checkInSimilarityScore > 0
            ? existingRecord.checkInSimilarityScore
            : existingRecord.similarityScore,
        checkOutSimilarityScore: 0.0,
        checkInLatitude: null,
        checkInLongitude: null,
        checkInMethod: 'Face + Geofence',
        checkOutMethod: '',
        durationHours: 0.0,
        durationMinutes: 0,
        notes: existingRecord.notes,
        createdAt: existingRecord.markedAt,
      );
      updatedSessions.add(legacySession);
      activeIndex = 0;
    }

    // 3. If no active session found, reject checkout safely
    if (activeIndex == -1) {
      return AttendanceVerificationResult(
        allowed: false,
        similarityScore: similarityScore,
        verificationStatus: 'No Active Session',
        message: 'No active check-in session found.',
        capturedImagePath: '',
      );
    }

    // 4. Complete only the active session
    final activeSession = updatedSessions[activeIndex];
    if (activeSession.isOd) {
      return AttendanceVerificationResult(
        allowed: false,
        similarityScore: similarityScore,
        verificationStatus: 'Active Session is OD',
        message: 'The active session is an On-Duty session. Please complete On-Duty from the OD card.',
        capturedImagePath: '',
      );
    }

    int sessionDurationMinutes = 0;
    double sessionDurationHours = 0.0;

    final inMin = _parseMinutes(activeSession.checkInTime);
    final outMin = _parseMinutes(time);
    if (inMin != null && outMin != null) {
      int diff = outMin - inMin;
      if (diff < 0) {
        diff += 1440; // Overnight wrap-around
      }
      sessionDurationMinutes = diff;
      sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
    }

    final completedSession = activeSession.copyWith(
      checkOutTime: time,
      checkOutVerificationStatus: verificationStatus,
      checkOutSimilarityScore: similarityScore,
      checkOutLatitude: currentLatitude,
      checkOutLongitude: currentLongitude,
      checkOutMethod: 'Face + Geofence',
      durationHours: sessionDurationHours,
      durationMinutes: sessionDurationMinutes,
    );
    updatedSessions[activeIndex] = completedSession;

    // 5. Calculate total daily hours as non-overlapping union of all completed sessions
    final totalDailyHours = AttendanceRecord.calculateNonOverlappingDurationHours(updatedSessions);

    final employee = await _getEmployeeById(employeeId);
    final isDynamic = employee?.isDynamicEmployee ?? false;
    final requiredHours = existingRecord.requiredHours > 0
        ? existingRecord.requiredHours
        : ((employee?.requiredWorkingHours ?? 0) > 0
            ? employee!.requiredWorkingHours
            : 9.0);

    final shortfallHours = (requiredHours - totalDailyHours).clamp(0, requiredHours);
    final shortfallMins = (shortfallHours * 60).ceil();
    final approvedPermissionMins = await _getApprovedPermissionMinutes(employeeId, date);

    String finalStatus = existingRecord.status;
    String updatedNotes = existingRecord.notes;

    if (shortfallMins == 0) {
      if (isDynamic) {
        finalStatus = 'Completed';
        updatedNotes = 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Completed ${requiredHours.toStringAsFixed(0)} hrs target)';
      } else {
        finalStatus = existingRecord.status == 'Late' ? 'Late' : 'Completed';
        updatedNotes = 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Completed shift)';
      }
    } else {
      if (approvedPermissionMins >= shortfallMins) {
        finalStatus = isDynamic ? 'Completed' : (existingRecord.status == 'Late' ? 'Late' : 'Completed');
        updatedNotes = 'Authorized early checkout (covers ${shortfallMins} mins)';
      } else if (approvedPermissionMins > 0) {
        final unauthorizedMins = shortfallMins - approvedPermissionMins;
        finalStatus = 'Insufficient hours';
        updatedNotes = existingRecord.notes.isNotEmpty
            ? '${existingRecord.notes} | Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)'
            : 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)';
      } else {
        final unauthorizedMins = shortfallMins - approvedPermissionMins;
        finalStatus = 'Insufficient hours';
        updatedNotes = existingRecord.notes.isNotEmpty
            ? '${existingRecord.notes} | Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Insufficient hours, $unauthorizedMins mins unauthorized)'
            : 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Insufficient hours, $unauthorizedMins mins unauthorized)';
      }
    }

    // 6. Update the AttendanceRecord preserving top-level legacy fields
    final empUuid = employee?.employeeUuid.trim() ?? '';
    final updatedRecord = existingRecord.copyWith(
      employeeUuid: empUuid.isNotEmpty ? empUuid : existingRecord.employeeUuid,
      employeeCode: employeeCode.isNotEmpty ? employeeCode : existingRecord.employeeCode,
      employeeName: employeeName.isNotEmpty ? employeeName : existingRecord.employeeName,
      checkOutTime: time,
      checkOutVerificationStatus: verificationStatus,
      checkOutSimilarityScore: similarityScore,
      totalHours: totalDailyHours,
      status: finalStatus,
      notes: updatedNotes,
      sessions: updatedSessions,
    );

    final actualNormDate = _normalizeDateKey(existingRecord.date.isNotEmpty ? existingRecord.date : date);
    final resolvedCode = employeeCode.isNotEmpty
        ? employeeCode
        : existingRecord.employeeCode.trim().toUpperCase();
    final actualDocId = resolvedCode.isNotEmpty
        ? '${resolvedCode}_${actualNormDate.replaceAll('-', '')}'
        : '${employeeId}_${actualNormDate.replaceAll('-', '')}';

    // 7. Update Firestore first, then local cache upon success
    try {
      await _recordsRef.doc(actualDocId).set(updatedRecord.toMap(), SetOptions(merge: true));
      if (existingRecord.employeeCode.isNotEmpty && existingRecord.employeeCode != resolvedCode) {
        await _recordsRef
            .doc('${existingRecord.employeeCode}_${actualNormDate.replaceAll('-', '')}')
            .set(updatedRecord.toMap(), SetOptions(merge: true));
      }
    } catch (_) {
      return AttendanceVerificationResult(
        allowed: false,
        similarityScore: similarityScore,
        verificationStatus: 'Failed',
        message: 'Failed to record check-out. Please try again.',
        capturedImagePath: '',
      );
    }

    _localMemoryCache['${employeeId}_$date'] = updatedRecord;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRecord;
    _localMemoryCache['${employeeId}_$actualNormDate'] = updatedRecord;
    _localMemoryCache['${employeeId}_${existingRecord.date}'] = updatedRecord;
    _localMemoryCache[actualDocId] = updatedRecord;
    if (employeeCode.isNotEmpty) {
      _localMemoryCache['${employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${employeeCode}_$normDate'] = updatedRecord;
      _localMemoryCache['${employeeCode}_$actualNormDate'] = updatedRecord;
      _localMemoryCache['${employeeCode}_${existingRecord.date}'] = updatedRecord;
    }
    if (existingRecord.employeeCode.isNotEmpty) {
      _localMemoryCache['${existingRecord.employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${existingRecord.employeeCode}_$normDate'] = updatedRecord;
      _localMemoryCache['${existingRecord.employeeCode}_$actualNormDate'] = updatedRecord;
      _localMemoryCache['${existingRecord.employeeCode}_${existingRecord.date}'] = updatedRecord;
    }

    return AttendanceVerificationResult(
      allowed: true,
      similarityScore: similarityScore,
      verificationStatus: verificationStatus,
      message: 'Check out successful.',
      capturedImagePath: '',
    );
  }

  @override
  Future<AttendanceVerificationResult> startOdAttendanceSession({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required int assignmentId,
    String purpose = '',
    String destination = '',
    String destinationAddress = '',
    double? latitude,
    double? longitude,
    double? destinationLatitude,
    double? destinationLongitude,
    int destinationRadius = 100,
    bool startOdFromHome = false,
    String? projectCode,
    String? projectId,
    String notes = '',
  }) async {
    final normDate = _normalizeDateKey(date);
    if (employeeCode.isEmpty) {
      final emp = await _getEmployeeById(employeeId);
      employeeCode = emp?.employeeId.trim().toUpperCase() ?? '';
    }
    final docId = '${employeeId}_${normDate.replaceAll('-', '')}';

    String? effectiveProjectCode = projectCode;
    String? effectiveProjectId = projectId;

    // 1. Validate that the assignment exists and is not cancelled/rejected
    if (assignmentId > 0) {
      try {
        final assignDoc = await _firestore.collection('on_duty_assignments').doc(assignmentId.toString()).get();
        if (assignDoc.exists && assignDoc.data() != null) {
          final assignData = assignDoc.data()!;
          final assignStatus = (assignData['status'] ?? '').toString().toUpperCase();
          if (assignStatus == 'CANCELLED' || assignStatus == 'REJECTED') {
            return const AttendanceVerificationResult(
              allowed: false,
              similarityScore: 1.0,
              verificationStatus: 'Invalid Assignment',
              message: 'This On-Duty assignment has been cancelled or rejected.',
              capturedImagePath: '',
            );
          }
          if (effectiveProjectCode == null || effectiveProjectCode.isEmpty) {
            effectiveProjectCode = assignData['project_code'] as String?;
          }
          if (effectiveProjectId == null || effectiveProjectId.isEmpty) {
            effectiveProjectId = assignData['project_id'] as String?;
          }
        }
      } catch (_) {}
    }

    // 2. Fetch existing attendance record
    AttendanceRecord? existingRecord = await getAttendanceRecordForDate(employeeId, date);

    // 3. Mutual exclusion & Auto-close active office session
    List<AttendanceSession> updatedSessions = [];
    bool alreadyActiveSameOd = false;

    if (existingRecord != null) {
      // Filter out 0-minute ghost duplicate OD sessions created by re-triggers
      final cleanSessions = existingRecord.sessions.where((s) {
        if (s.isOd && s.durationMinutes == 0 && s.checkInTime.isNotEmpty && s.checkInTime == s.checkOutTime) {
          if (s.checkOutVerificationStatus.contains('New OD') || s.checkOutVerificationStatus.contains('Auto Checked Out')) {
            return false;
          }
        }
        return true;
      }).toList();

      updatedSessions = List<AttendanceSession>.from(cleanSessions);

      for (int i = 0; i < updatedSessions.length; i++) {
        final s = updatedSessions[i];
        if (s.isActive) {
          if (s.isOffice) {
            // Auto close active office session with current time
            final inMin = _parseMinutes(s.checkInTime);
            final outMin = _parseMinutes(time);
            int sessMins = 0;
            double sessHours = 0.0;
            if (inMin != null && outMin != null && outMin >= inMin) {
              sessMins = outMin - inMin;
              sessHours = double.parse((sessMins / 60.0).toStringAsFixed(2));
            }
            updatedSessions[i] = s.copyWith(
              checkOutTime: time,
              checkOutVerificationStatus: 'Auto Checked Out for OD',
              durationMinutes: sessMins,
              durationHours: sessHours,
            );
          } else if (s.isOd) {
            final isSameAssign = assignmentId != null && s.assignmentId != null && s.assignmentId == assignmentId;
            final isSameTime = s.checkInTime == time;
            final isSamePurpose = purpose.isNotEmpty && s.purpose != null && s.purpose!.trim().toLowerCase() == purpose.trim().toLowerCase();

            if (isSameAssign || isSameTime || isSamePurpose) {
              // Same OD trip triggered again — update without duplicating
              updatedSessions[i] = s.copyWith(
                assignmentId: assignmentId ?? s.assignmentId,
                destination: destination.isNotEmpty ? destination : s.destination,
                destinationAddress: destinationAddress.isNotEmpty ? destinationAddress : s.destinationAddress,
                checkInLatitude: latitude ?? s.checkInLatitude,
                checkInLongitude: longitude ?? s.checkInLongitude,
                notes: notes.isNotEmpty ? notes : s.notes,
              );
              alreadyActiveSameOd = true;
            } else {
              // Auto close genuinely different previous OD session
              final inMin = _parseMinutes(s.checkInTime);
              final outMin = _parseMinutes(time);
              int sessMins = 0;
              double sessHours = 0.0;
              if (inMin != null && outMin != null && outMin >= inMin) {
                sessMins = outMin - inMin;
                sessHours = double.parse((sessMins / 60.0).toStringAsFixed(2));
              }
              updatedSessions[i] = s.copyWith(
                checkOutTime: time,
                checkOutVerificationStatus: 'Auto Checked Out for New OD',
                durationMinutes: sessMins,
                durationHours: sessHours,
              );
            }
          }
        }
      }
    }

    // 4. Determine status (Present vs Late based on scheduled check-in time)
    final employee = await _getEmployeeById(employeeId);
    String status = 'Present';
    final odVerStatus = startOdFromHome ? 'OD Starts from Home' : 'OD Verified';
    String initialNotes = notes.isNotEmpty
        ? notes
        : '${startOdFromHome ? "OD Starts from Home" : "On Duty"}: ${purpose.isNotEmpty ? purpose : "Field Duty"}${destination.isNotEmpty ? " ($destination)" : ""}';

    // 5. Create new OD session only if not already active
    if (!alreadyActiveSameOd) {
      final newSessionIndex = updatedSessions.length + 1;
      final sessionUuid = 'session_${DateTime.now().millisecondsSinceEpoch}_$newSessionIndex';
      final newSession = AttendanceSession(
        id: sessionUuid,
        type: 'od',
        checkInTime: time,
        checkOutTime: '',
        checkInVerificationStatus: odVerStatus,
        checkOutVerificationStatus: '',
        checkInSimilarityScore: 1.0,
        checkOutSimilarityScore: 0.0,
        checkInLatitude: latitude,
        checkInLongitude: longitude,
        destinationLatitude: destinationLatitude,
        destinationLongitude: destinationLongitude,
        destinationRadius: destinationRadius > 0 ? destinationRadius : 100,
        checkInMethod: startOdFromHome ? 'OD Starts from Home (GPS)' : 'OD GPS + Photo',
        checkOutMethod: '',
        assignmentId: assignmentId,
        purpose: purpose,
        destination: destination,
        destinationAddress: destinationAddress,
        projectCode: effectiveProjectCode,
        projectId: effectiveProjectId,
        durationHours: 0.0,
        durationMinutes: 0,
        notes: initialNotes,
        createdAt: DateTime.now().toIso8601String(),
      );

      // 6. Append new OD session (preserving/closing legacy office session if sessions list was empty)
      if (updatedSessions.isEmpty &&
          existingRecord != null &&
          existingRecord.effectiveCheckInTime.isNotEmpty) {
        final legacyCheckIn = existingRecord.effectiveCheckInTime;
        final isLegacyCompleted = existingRecord.checkOutTime.isNotEmpty;
        final legacyOut = isLegacyCompleted ? existingRecord.checkOutTime : time;
        final inMin = _parseMinutes(legacyCheckIn);
        final outMin = _parseMinutes(legacyOut);
        int legacyMins = (existingRecord.totalHours * 60).round();
        double legacyHrs = existingRecord.totalHours;
        if (!isLegacyCompleted && inMin != null && outMin != null && outMin >= inMin) {
          legacyMins = outMin - inMin;
          legacyHrs = double.parse((legacyMins / 60.0).toStringAsFixed(2));
        }
        updatedSessions.add(AttendanceSession(
          id: 'session_legacy_1',
          type: 'office',
          checkInTime: legacyCheckIn,
          checkOutTime: legacyOut,
          checkInVerificationStatus: existingRecord.checkInVerificationStatus.isNotEmpty
              ? existingRecord.checkInVerificationStatus
              : existingRecord.verificationStatus,
          checkOutVerificationStatus: isLegacyCompleted
              ? existingRecord.checkOutVerificationStatus
              : 'Auto Checked Out for OD',
          checkInSimilarityScore: existingRecord.checkInSimilarityScore > 0
              ? existingRecord.checkInSimilarityScore
              : existingRecord.similarityScore,
          checkOutSimilarityScore: isLegacyCompleted ? existingRecord.checkOutSimilarityScore : 1.0,
          durationHours: legacyHrs,
          durationMinutes: legacyMins,
          notes: existingRecord.notes,
          createdAt: existingRecord.markedAt,
        ));
      }
      updatedSessions.add(newSession);
    }

    final AttendanceRecord updatedRecord;
    final empUuid = employee?.employeeUuid.trim() ?? '';
    if (existingRecord != null) {
      updatedRecord = existingRecord.copyWith(
        employeeUuid: empUuid.isNotEmpty ? empUuid : existingRecord.employeeUuid,
        employeeCode: employeeCode.isNotEmpty ? employeeCode : existingRecord.employeeCode,
        employeeName: employeeName.isNotEmpty ? employeeName : existingRecord.employeeName,
        time: existingRecord.time.isNotEmpty ? existingRecord.time : time,
        checkInTime: existingRecord.checkInTime.isNotEmpty ? existingRecord.checkInTime : time,
        checkOutTime: '', // Active OD session, keep blank
        status: 'On Duty',
        verificationStatus: existingRecord.verificationStatus.isNotEmpty
            ? existingRecord.verificationStatus
            : odVerStatus,
        similarityScore: existingRecord.similarityScore > 0
            ? existingRecord.similarityScore
            : 1.0,
        totalHours: existingRecord.totalHours,
        notes: existingRecord.notes.isNotEmpty ? existingRecord.notes : initialNotes,
        markedAt: existingRecord.markedAt.isNotEmpty
            ? existingRecord.markedAt
            : DateTime.now().toIso8601String(),
        sessions: updatedSessions,
      );
    } else {
      updatedRecord = AttendanceRecord(
        id: employeeId * 10000 + DateTime.now().millisecondsSinceEpoch % 10000,
        employeeId: employeeId,
        employeeUuid: empUuid,
        employeeCode: employeeCode,
        employeeName: employeeName,
        date: normDate,
        time: time,
        checkInTime: time,
        checkOutTime: '',
        status: 'On Duty',
        verificationStatus: odVerStatus,
        similarityScore: 1.0,
        checkInVerificationStatus: odVerStatus,
        checkInSimilarityScore: 1.0,
        totalHours: 0.0,
        notes: initialNotes,
        markedAt: DateTime.now().toIso8601String(),
        sessions: updatedSessions,
      );
    }

    try {
      await _saveRecordIsolated(updatedRecord, normDate.replaceAll('-', ''));
    } catch (_) {
      return const AttendanceVerificationResult(
        allowed: false,
        similarityScore: 1.0,
        verificationStatus: 'Failed',
        message: 'Failed to record On-Duty session. Please try again.',
        capturedImagePath: '',
      );
    }

    _localMemoryCache['${employeeId}_$date'] = updatedRecord;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRecord;
    if (employeeCode.isNotEmpty) {
      _localMemoryCache['${employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${employeeCode}_$normDate'] = updatedRecord;
    }

    return const AttendanceVerificationResult(
      allowed: true,
      similarityScore: 1.0,
      verificationStatus: 'OD Verified',
      message: 'On-Duty session started.',
      capturedImagePath: '',
    );
  }

  @override
  Future<AttendanceVerificationResult> completeOdAttendanceSession({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required int assignmentId,
    double? latitude,
    double? longitude,
    double? destinationLatitude,
    double? destinationLongitude,
    int destinationRadius = 100,
    String afterCompletionOption = 'RETURN_TO_OFFICE',
  }) async {
    final normDate = _normalizeDateKey(date);
    final preEmp = await _getEmployeeById(employeeCode.isNotEmpty ? employeeCode : employeeId);
    if (employeeCode.isEmpty) {
      employeeCode = preEmp?.employeeId.trim().toUpperCase() ?? '';
    }
    final preEmpUuid = preEmp?.employeeUuid.trim() ?? '';
    final docId = '${employeeId}_${normDate.replaceAll('-', '')}';

    AttendanceRecord? existingRecord = await getAttendanceRecordForDate(employeeId, date);
    if (existingRecord == null) {
      return const AttendanceVerificationResult(
        allowed: false,
        similarityScore: 1.0,
        verificationStatus: 'No Active Session',
        message: 'No active On-Duty session found.',
        capturedImagePath: '',
      );
    }

    List<AttendanceSession> updatedSessions = List<AttendanceSession>.from(existingRecord.sessions);
    int activeIndex = updatedSessions.indexWhere(
      (s) => s.isActive && (s.isOd || (assignmentId > 0 && s.assignmentId == assignmentId)),
    );

    if (activeIndex == -1) {
      return const AttendanceVerificationResult(
        allowed: false,
        similarityScore: 1.0,
        verificationStatus: 'No Active Session',
        message: 'No active On-Duty session found.',
        capturedImagePath: '',
      );
    }

    final activeSession = updatedSessions[activeIndex];

    final targetLat = destinationLatitude ?? activeSession.destinationLatitude;
    final targetLng = destinationLongitude ?? activeSession.destinationLongitude;
    final targetRadius = destinationRadius > 0
        ? destinationRadius
        : (activeSession.destinationRadius > 0 ? activeSession.destinationRadius : 100);

    // Destination Geofence verification - enforce when checking out directly from OD or assigning next OD
    final optionUpper = afterCompletionOption.toUpperCase();
    final isCheckoutFromOd = optionUpper.contains('CHECKOUT');
    final isAssignNextOd = optionUpper.contains('ASSIGN_NEXT');
    final isGeofenceRequired = isCheckoutFromOd || isAssignNextOd;

    if (isGeofenceRequired && targetLat != null && targetLng != null && targetLat != 0 && targetLng != 0) {
      if (latitude == null || longitude == null || latitude == 0 || longitude == 0) {
        return const AttendanceVerificationResult(
          allowed: false,
          similarityScore: 1.0,
          verificationStatus: 'GPS Required',
          message: 'GPS location is required to verify destination arrival.',
          capturedImagePath: '',
        );
      }

      final distance = _distanceInMeters(
        startLatitude: targetLat,
        startLongitude: targetLng,
        endLatitude: latitude,
        endLongitude: longitude,
      );

      if (distance > targetRadius) {
        final distRounded = distance.round();
        return AttendanceVerificationResult(
          allowed: false,
          similarityScore: 1.0,
          verificationStatus: 'Outside Destination',
          message: 'You are not at the selected destination. Please reach the destination before completing OD. (Distance: ${distRounded}m, Allowed: within ${targetRadius}m)',
          capturedImagePath: '',
        );
      }
    }

    int sessionDurationMinutes = 0;
    double sessionDurationHours = 0.0;

    final inMin = _parseMinutes(activeSession.checkInTime);
    final outMin = _parseMinutes(time);
    if (inMin != null && outMin != null && outMin >= inMin) {
      sessionDurationMinutes = outMin - inMin;
      sessionDurationHours = double.parse((sessionDurationMinutes / 60.0).toStringAsFixed(2));
    }

    final completedSession = activeSession.copyWith(
      checkOutTime: time,
      checkOutVerificationStatus: 'OD Completed',
      checkOutSimilarityScore: 1.0,
      checkOutLatitude: latitude,
      checkOutLongitude: longitude,
      destinationLatitude: targetLat,
      destinationLongitude: targetLng,
      destinationRadius: targetRadius,
      checkOutMethod: 'OD GPS Capture',
      durationHours: sessionDurationHours,
      durationMinutes: sessionDurationMinutes,
    );
    updatedSessions[activeIndex] = completedSession;

    if (isCheckoutFromOd) {
      // Close any other active sessions in updatedSessions so none are left running
      for (int i = 0; i < updatedSessions.length; i++) {
        if (updatedSessions[i].isActive) {
          final inM = _parseMinutes(updatedSessions[i].checkInTime);
          final outM = _parseMinutes(time);
          int sMins = 0;
          double sHrs = 0.0;
          if (inM != null && outM != null && outM >= inM) {
            sMins = outM - inM;
            sHrs = double.parse((sMins / 60.0).toStringAsFixed(2));
          }
          updatedSessions[i] = updatedSessions[i].copyWith(
            checkOutTime: time,
            checkOutVerificationStatus: 'OD Checkout Closed Session',
            checkOutSimilarityScore: 1.0,
            durationHours: sHrs,
            durationMinutes: sMins,
          );
        }
      }
    } else if (!isAssignNextOd) {
      final hasActiveOffice = updatedSessions.any((s) => s.isActive);
      if (!hasActiveOffice) {
        // Start a new active office session because employee has returned to office
        final officeSessionUuid = 'session_${DateTime.now().millisecondsSinceEpoch}_${updatedSessions.length + 1}';
        updatedSessions.add(AttendanceSession(
          id: officeSessionUuid,
          type: 'office',
          checkInTime: time,
          checkOutTime: '',
          checkInVerificationStatus: 'Returned to Office',
          checkOutVerificationStatus: '',
          checkInSimilarityScore: 1.0,
          checkOutSimilarityScore: 0.0,
          checkInLatitude: latitude,
          checkInLongitude: longitude,
          checkInMethod: 'OD Return to Office',
          durationHours: 0.0,
          durationMinutes: 0,
          notes: 'Resumed office shift after returning from On-Duty',
          createdAt: DateTime.now().toIso8601String(),
        ));
      }
    }

    // Calculate total daily hours as non-overlapping union of all completed sessions (Office + OD + Breaks)
    final totalDailyHours = AttendanceRecord.calculateNonOverlappingDurationHours(updatedSessions);

    String finalStatus = existingRecord.status;
    String updatedNotes = existingRecord.notes;

    if (isCheckoutFromOd) {
      final employee = await _getEmployeeById(employeeId);
      final isDynamic = employee?.isDynamicEmployee ?? false;
      final requiredHours = (employee?.requiredWorkingHours ?? 0) > 0
          ? employee!.requiredWorkingHours
          : 9.0;

      final shortfallHours = (requiredHours - totalDailyHours).clamp(0, requiredHours);
      final shortfallMins = (shortfallHours * 60).ceil();
      final approvedPermissionMins = await _getApprovedPermissionMinutes(employeeId, date);

      if (shortfallMins == 0) {
        if (isDynamic) {
          finalStatus = 'Completed';
          updatedNotes = 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Completed ${requiredHours.toStringAsFixed(0)} hrs target)';
        } else {
          finalStatus = existingRecord.status == 'Late' ? 'Late' : 'Completed';
          updatedNotes = 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Completed On-Duty shift)';
        }
      } else {
        if (approvedPermissionMins >= shortfallMins) {
          finalStatus = isDynamic ? 'Completed' : (existingRecord.status == 'Late' ? 'Late' : 'Completed');
          updatedNotes = 'Authorized early checkout (covers ${shortfallMins} mins)';
        } else if (approvedPermissionMins > 0) {
          final unauthorizedMins = shortfallMins - approvedPermissionMins;
          finalStatus = 'Insufficient hours';
          updatedNotes = existingRecord.notes.isNotEmpty
              ? '${existingRecord.notes} | Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)'
              : 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)';
        } else {
          final unauthorizedMins = shortfallMins - approvedPermissionMins;
          finalStatus = 'Insufficient hours';
          updatedNotes = existingRecord.notes.isNotEmpty
              ? '${existingRecord.notes} | Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Insufficient hours, $unauthorizedMins mins unauthorized)'
              : 'Worked ${totalDailyHours.toStringAsFixed(1)} hrs (Insufficient hours, $unauthorizedMins mins unauthorized)';
        }
      }
    }

    if (!isCheckoutFromOd && (finalStatus == 'On Duty' || finalStatus == 'Insufficient hours')) {
      finalStatus = (existingRecord.status.toLowerCase() == 'late') ? 'Late' : 'Present';
    }

    final updatedRecord = existingRecord.copyWith(
      employeeUuid: preEmpUuid.isNotEmpty ? preEmpUuid : existingRecord.employeeUuid,
      employeeCode: employeeCode.isNotEmpty ? employeeCode : existingRecord.employeeCode,
      employeeName: employeeName.isNotEmpty ? employeeName : existingRecord.employeeName,
      checkOutTime: isCheckoutFromOd ? time : '',
      checkOutVerificationStatus: isCheckoutFromOd ? 'OD Location Verified' : '',
      checkOutSimilarityScore: isCheckoutFromOd ? 1.0 : 0.0,
      status: finalStatus,
      notes: updatedNotes,
      totalHours: totalDailyHours,
      sessions: updatedSessions,
    );

    try {
      await _saveRecordIsolated(updatedRecord, normDate.replaceAll('-', ''));
      if (existingRecord.employeeCode.isNotEmpty &&
          existingRecord.employeeCode.trim().toUpperCase() != employeeCode.trim().toUpperCase()) {
        await _recordsRef
            .doc('${existingRecord.employeeCode.trim().toUpperCase()}_${normDate.replaceAll('-', '')}')
            .set(updatedRecord.toMap(), SetOptions(merge: true));
      }
    } catch (_) {
      return const AttendanceVerificationResult(
        allowed: false,
        similarityScore: 1.0,
        verificationStatus: 'Failed',
        message: 'Failed to complete On-Duty session. Please try again.',
        capturedImagePath: '',
      );
    }

    _localMemoryCache['${employeeId}_$date'] = updatedRecord;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRecord;
    if (employeeCode.isNotEmpty) {
      _localMemoryCache['${employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${employeeCode}_$normDate'] = updatedRecord;
    }
    if (existingRecord.employeeCode.isNotEmpty) {
      _localMemoryCache['${existingRecord.employeeCode}_$date'] = updatedRecord;
      _localMemoryCache['${existingRecord.employeeCode}_$normDate'] = updatedRecord;
    }

    return const AttendanceVerificationResult(
      allowed: true,
      similarityScore: 1.0,
      verificationStatus: 'OD Completed',
      message: 'On-Duty session completed.',
      capturedImagePath: '',
    );
  }

  bool _isWeeklyOffDay(Employee? employee, String dateStr, [DateTime? referenceDate]) {
    DateTime? dt;
    final cleaned = dateStr.trim();
    if (cleaned.isNotEmpty) {
      try {
        final iso = DateTime.tryParse(cleaned);
        if (iso != null) {
          dt = iso;
        } else {
          final parts = cleaned.split(RegExp(r'[-/]'));
          if (parts.length == 3) {
            if (parts[0].length == 4) {
              dt = DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
            } else if (parts[2].length == 4) {
              dt = DateTime(int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0]));
            }
          }
        }
      } catch (_) {}
    }
    dt ??= referenceDate ?? DateTime.now();

    final dayName = DateFormat('EEEE').format(dt).toLowerCase();
    if (employee != null && employee.weeklyOffDay.trim().isNotEmpty) {
      final offDays = employee.weeklyOffDay
          .toLowerCase()
          .split(RegExp(r'[,/|]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      return offDays.contains(dayName);
    }
    return dt.weekday == DateTime.sunday;
  }

  String _normalizeDateKey(String dateStr) {
    final parts = dateStr.split(RegExp(r'[-/]'));
    if (parts.length == 3) {
      if (parts[0].length == 4) {
        return '${parts[0]}-${parts[1].padLeft(2, '0')}-${parts[2].padLeft(2, '0')}';
      } else if (parts[2].length == 4) {
        return '${parts[2]}-${parts[1].padLeft(2, '0')}-${parts[0].padLeft(2, '0')}';
      }
    }
    return dateStr;
  }

  @override
  Future<void> markAttendance({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required String verificationStatus,
    required double similarityScore,
    required String status,
    String notes = '',
  }) async {
    final normDate = _normalizeDateKey(date);
    final docId = '${employeeId}_${normDate.replaceAll('-', '')}';
    final emp = await _getEmployeeById(employeeCode.isNotEmpty ? employeeCode : employeeId);
    final empUuid = emp?.employeeUuid.trim() ?? '';

    final rec = AttendanceRecord(
      id: employeeId * 10000 + DateTime.now().millisecondsSinceEpoch % 10000,
      employeeId: employeeId,
      employeeUuid: empUuid,
      employeeCode: employeeCode,
      employeeName: employeeName,
      date: normDate,
      time: time,
      checkInTime: time,
      checkOutTime: '',
      status: status,
      verificationStatus: verificationStatus,
      similarityScore: similarityScore,
      notes: notes,
      markedAt: DateTime.now().toIso8601String(),
      sessions: [
        AttendanceSession(
          id: 'session_${DateTime.now().millisecondsSinceEpoch}_1',
          type: 'office',
          checkInTime: time,
          checkOutTime: '',
          checkInVerificationStatus: verificationStatus,
          checkInSimilarityScore: similarityScore,
          createdAt: DateTime.now().toIso8601String(),
        ),
      ],
    );
    _localMemoryCache['${employeeId}_$date'] = rec;
    _localMemoryCache['${employeeId}_$normDate'] = rec;
    if (empUuid.isNotEmpty) {
      _localMemoryCache['${empUuid}_$date'] = rec;
      _localMemoryCache['${empUuid}_$normDate'] = rec;
    }
    if (employeeCode.isNotEmpty) {
      _localMemoryCache['${employeeCode}_$date'] = rec;
      _localMemoryCache['${employeeCode}_$normDate'] = rec;
    }

    try {
      await _saveRecordIsolated(rec, normDate.replaceAll('-', ''));
    } catch (_) {}
  }

  @override
  Future<void> checkOut({
    required int employeeId,
    required String date,
    required String checkOutTime,
    required String verificationStatus,
    required double similarityScore,
  }) async {
    final normDate = _normalizeDateKey(date);
    final preEmp = await _getEmployeeById(employeeId);
    final preEmpCode = preEmp?.employeeId.trim().toUpperCase() ?? '';
    final docId = preEmpCode.isNotEmpty
        ? '${preEmpCode}_${normDate.replaceAll('-', '')}'
        : '${employeeId}_${normDate.replaceAll('-', '')}';
    final docRef = _recordsRef.doc(docId);

    AttendanceRecord? record;
    try {
      final snap = await docRef.get();
      if (snap.exists && snap.data() != null) {
        final docCode = _extractDocEmpCode(snap.data()!);
        if (preEmpCode.isEmpty || docCode.isEmpty || docCode == preEmpCode) {
          record = AttendanceRecord.fromMap(snap.data()!);
        }
      }
    } catch (_) {}

    record ??= await getAttendanceRecordForDate(employeeId, date);
    if (record == null || (!record.sessions.any((s) => s.isActive) && !(record.sessions.isEmpty && record.effectiveCheckInTime.isNotEmpty && record.checkOutTime.isEmpty))) {
      final activeRec = await getActiveAttendanceRecord(employeeId);
      if (activeRec != null) {
        record = activeRec;
      }
    }
    if (record == null) return;

    final actualNormDate = _normalizeDateKey(record.date.isNotEmpty ? record.date : date);
    final targetCode = record.employeeCode.trim().isNotEmpty
        ? record.employeeCode.trim().toUpperCase()
        : preEmpCode;
    final actualDocId = targetCode.isNotEmpty
        ? '${targetCode}_${actualNormDate.replaceAll('-', '')}'
        : '${employeeId}_${actualNormDate.replaceAll('-', '')}';
    final actualDocRef = _recordsRef.doc(actualDocId);

    // Update active session inside sessions list if present
    final List<AttendanceSession> updatedSessions = List<AttendanceSession>.from(record.sessions);
    final activeIdx = updatedSessions.indexWhere((s) => s.isActive);
    if (activeIdx != -1) {
      final activeSess = updatedSessions[activeIdx];
      final inMin = _parseMinutes(activeSess.checkInTime);
      final outMin = _parseMinutes(checkOutTime);
      int sessMins = 0;
      double sessHours = 0.0;
      if (inMin != null && outMin != null) {
        int diff = outMin - inMin;
        if (diff < 0) {
          diff += 1440; // Overnight wrap-around
        }
        sessMins = diff;
        sessHours = double.parse((sessMins / 60.0).toStringAsFixed(2));
      }
      updatedSessions[activeIdx] = activeSess.copyWith(
        checkOutTime: checkOutTime,
        checkOutVerificationStatus: verificationStatus,
        checkOutSimilarityScore: similarityScore,
        durationMinutes: sessMins,
        durationHours: sessHours,
      );
    } else if (updatedSessions.isEmpty && record.effectiveCheckInTime.isNotEmpty) {
      final inMin = _parseMinutes(record.effectiveCheckInTime);
      final outMin = _parseMinutes(checkOutTime);
      int sessMins = 0;
      double sessHours = 0.0;
      if (inMin != null && outMin != null) {
        int diff = outMin - inMin;
        if (diff < 0) {
          diff += 1440;
        }
        sessMins = diff;
        sessHours = double.parse((sessMins / 60.0).toStringAsFixed(2));
      }
      updatedSessions.add(AttendanceSession(
        id: 'session_1',
        type: 'office',
        checkInTime: record.effectiveCheckInTime,
        checkOutTime: checkOutTime,
        checkOutVerificationStatus: verificationStatus,
        checkOutSimilarityScore: similarityScore,
        durationMinutes: sessMins,
        durationHours: sessHours,
      ));
    }

    double hours = updatedSessions.isNotEmpty
        ? AttendanceRecord.calculateNonOverlappingDurationHours(updatedSessions)
        : 0.0;
    if (hours == 0.0) {
      final inTime = record.effectiveCheckInTime;
      if (inTime.isNotEmpty && checkOutTime.isNotEmpty) {
        try {
          final inMin = _parseMinutes(inTime);
          final outMin = _parseMinutes(checkOutTime);
          if (inMin != null && outMin != null) {
            int diff = outMin - inMin;
            if (diff < 0) {
              diff += 1440;
            }
            hours = double.parse((diff / 60.0).toStringAsFixed(2));
          }
        } catch (_) {}
      }
    }

    final employee = await _getEmployeeById(employeeId);
    final isWeeklyOff = _isWeeklyOffDay(employee, date);
    final isDynamic = employee?.isDynamicEmployee ?? false;
    final requiredHours = (employee?.requiredWorkingHours ?? 0) > 0
        ? employee!.requiredWorkingHours
        : 9.0;

    final shortfallHours = (requiredHours - hours).clamp(0, requiredHours);
    final shortfallMins = (shortfallHours * 60).ceil();
    final approvedPermissionMins = await _getApprovedPermissionMinutes(employeeId, date);

    final bool isOdRelated = _isOdRecord(record) ||
        verificationStatus.contains('OD') ||
        verificationStatus == 'AUTO_OFFICE_CHECKOUT_FOR_OD';

    String finalStatus = record.status;
    String updatedNotes = record.notes;

    if (isOdRelated && checkOutTime.trim().isEmpty) {
      final isLate = record.status.toLowerCase() == 'late';
      finalStatus = isLate ? 'Late' : (record.status.isNotEmpty && record.status.toLowerCase() != 'absent' ? record.status : 'Present');
      if (updatedNotes.isEmpty) {
        updatedNotes = 'On Duty Active';
      }
    } else if (isWeeklyOff) {
      finalStatus = 'Completed';
      updatedNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Weekly off attendance)';
    } else {
      if (shortfallMins == 0) {
        if (isDynamic) {
          finalStatus = 'Completed';
          updatedNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Completed ${requiredHours.toStringAsFixed(0)} hrs target)';
        } else {
          finalStatus = record.status == 'Late' ? 'Late' : 'Completed';
          updatedNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Completed shift)';
        }
      } else {
        if (approvedPermissionMins >= shortfallMins) {
          finalStatus = isDynamic ? 'Completed' : (record.status == 'Late' ? 'Late' : 'Completed');
          updatedNotes = 'Authorized early checkout (covers ${shortfallMins} mins)';
        } else if (approvedPermissionMins > 0) {
          final unauthorizedMins = shortfallMins - approvedPermissionMins;
          finalStatus = 'Insufficient hours';
          updatedNotes = record.notes.isNotEmpty
              ? '${record.notes} | Worked ${hours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)'
              : 'Worked ${hours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)';
        } else {
          final unauthorizedMins = shortfallMins - approvedPermissionMins;
          finalStatus = 'Insufficient hours';
          updatedNotes = record.notes.isNotEmpty
              ? '${record.notes} | Worked ${hours.toStringAsFixed(1)} hrs (Insufficient hours, $unauthorizedMins mins unauthorized)'
              : 'Worked ${hours.toStringAsFixed(1)} hrs (Insufficient hours, $unauthorizedMins mins unauthorized)';
        }
      }
    }

    final empUuid = (employee?.employeeUuid.trim() ?? '').isNotEmpty
        ? employee!.employeeUuid.trim()
        : ((preEmp?.employeeUuid.trim() ?? '').isNotEmpty
            ? preEmp!.employeeUuid.trim()
            : record.employeeUuid);
    final updatedRec = record.copyWith(
      employeeUuid: empUuid,
      checkOutTime: checkOutTime,
      totalHours: hours,
      status: finalStatus,
      notes: updatedNotes,
      sessions: updatedSessions,
    );
    _localMemoryCache['${employeeId}_$date'] = updatedRec;
    _localMemoryCache['${employeeId}_$normDate'] = updatedRec;
    _localMemoryCache['${employeeId}_$actualNormDate'] = updatedRec;
    _localMemoryCache['${employeeId}_${record.date}'] = updatedRec;
    _localMemoryCache[actualDocId] = updatedRec;
    if (record.employeeCode.isNotEmpty) {
      _localMemoryCache['${record.employeeCode}_$date'] = updatedRec;
      _localMemoryCache['${record.employeeCode}_$normDate'] = updatedRec;
      _localMemoryCache['${record.employeeCode}_$actualNormDate'] = updatedRec;
      _localMemoryCache['${record.employeeCode}_${record.date}'] = updatedRec;
    }

    try {
      await actualDocRef.set(updatedRec.toMap(), SetOptions(merge: true));

      final targetCode = record.employeeCode.trim().isNotEmpty
          ? record.employeeCode.trim().toUpperCase()
          : (employee?.employeeId.trim().toUpperCase() ?? '');
      final allSnap = await _recordsRef.get();
      for (final doc in allSnap.docs) {
        final data = doc.data();
        final docEmpIdRaw = data['employee_id'];
        final docEmpIdNum = docEmpIdRaw is int
            ? docEmpIdRaw
            : (int.tryParse(docEmpIdRaw?.toString() ?? '') ?? 0);
        final docEmpCode = _extractDocEmpCode(data);
        if (targetCode.isNotEmpty && docEmpCode.isNotEmpty && docEmpCode != targetCode) {
          continue;
        }
        final isEmpMatch = (targetCode.isNotEmpty && docEmpCode == targetCode) ||
            (employeeId != 0 &&
                docEmpIdNum == employeeId &&
                (docEmpCode.isEmpty || docEmpCode == targetCode));

        final docDate = (data['date'] ?? '').toString();
        final normDocDate = _normalizeDateKey(docDate);
        final isDateMatch = docDate == date || docDate == record.date || docDate.replaceAll('-', '') == actualNormDate.replaceAll('-', '') || normDocDate == actualNormDate || normDocDate == normDate;

        if (isEmpMatch && isDateMatch && doc.id != actualDocId) {
          await doc.reference.set(updatedRec.toMap(), SetOptions(merge: true));
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> adminSaveAttendance(AttendanceRecord record) async {
    final inTime = record.effectiveCheckInTime;
    final outTime = record.checkOutTime;
    double hours = record.sessions.isNotEmpty
        ? AttendanceRecord.calculateNonOverlappingDurationHours(record.sessions)
        : 0.0;
    if (hours == 0.0 && record.totalHours > 0) {
      hours = record.totalHours;
    }
    if (hours == 0.0 && inTime.isNotEmpty && outTime.isNotEmpty) {
      try {
        final inParts = inTime.split(':');
        final outParts = outTime.split(':');
        if (inParts.length >= 2 && outParts.length >= 2) {
          final inMin = int.parse(inParts[0]) * 60 + int.parse(inParts[1]);
          final outMin = int.parse(outParts[0]) * 60 + int.parse(outParts[1]);
          if (outMin > inMin) {
            hours = double.parse(((outMin - inMin) / 60.0).toStringAsFixed(2));
          }
        }
      } catch (_) {}
    }

    String status = record.status;
    String notes = record.notes;
    final resolvedEmployee = await _getEmployeeById(
      record.employeeUuid.isNotEmpty
          ? record.employeeUuid
          : (record.employeeCode.isNotEmpty ? record.employeeCode : record.employeeId),
    );
    final resolvedUuid = (resolvedEmployee?.employeeUuid.trim() ?? '').isNotEmpty
        ? resolvedEmployee!.employeeUuid.trim()
        : record.employeeUuid;

    if (inTime.isNotEmpty && outTime.isNotEmpty) {
      final employee = resolvedEmployee;
      final isWeeklyOff = _isWeeklyOffDay(employee, record.date);
      final isDynamic = employee?.isDynamicEmployee ?? false;
      final requiredHours = (employee?.requiredWorkingHours ?? 0) > 0
          ? employee!.requiredWorkingHours
          : 9.0;

      final shortfallHours = (requiredHours - hours).clamp(0, requiredHours);
      final shortfallMins = (shortfallHours * 60).ceil();
      final approvedPermissionMins = await _getApprovedPermissionMinutes(record.employeeId, record.date);

      int outMin = 0;
      try {
        final parts = outTime.split(':');
        if (parts.length >= 2) outMin = int.parse(parts[0]) * 60 + int.parse(parts[1]);
      } catch (_) {}
      int? empOutMin;
      if (employee != null && employee.outTime.trim().isNotEmpty) {
        empOutMin = _parseMinutes(employee.outTime);
      } else if (employee != null && employee.inTime.trim().isNotEmpty) {
        final parsedIn = _parseMinutes(employee.inTime);
        if (parsedIn != null) {
          empOutMin = (parsedIn + (requiredHours * 60).toInt()) % 1440;
        }
      }
      final isLateCheckout = empOutMin != null && empOutMin > 0 && outMin > empOutMin;

      final bool isOdRelated = _isOdRecord(record);

      if (isOdRelated && outTime.trim().isEmpty) {
        final isLate = record.status.toLowerCase() == 'late';
        status = isLate ? 'Late' : (record.status.isNotEmpty && record.status.toLowerCase() != 'absent' ? record.status : 'Present');
      } else if (isWeeklyOff) {
        status = 'Completed';
        notes = 'Worked ${hours.toStringAsFixed(1)} hrs (Weekly off attendance)${isLateCheckout ? ' | Late Checkout' : ''}';
      } else if (shortfallMins == 0) {
        if (isDynamic) {
          status = 'Completed';
          notes = 'Worked ${hours.toStringAsFixed(1)} hrs (Completed ${requiredHours.toStringAsFixed(0)} hrs target)${isLateCheckout ? ' | Late Checkout' : ''}';
        } else {
          status = record.status == 'Late' ? 'Late' : 'Completed';
          notes = 'Worked ${hours.toStringAsFixed(1)} hrs (Completed shift)${isLateCheckout ? ' | Late Checkout' : ''}';
        }
      } else {
        if (approvedPermissionMins >= shortfallMins) {
          status = isDynamic ? 'Completed' : (record.status == 'Late' ? 'Late' : 'Completed');
          notes = 'Authorized early checkout (covers ${shortfallMins} mins)';
        } else if (approvedPermissionMins > 0) {
          final unauthorizedMins = shortfallMins - approvedPermissionMins;
          status = 'Insufficient hours';
          notes = 'Worked ${hours.toStringAsFixed(1)} hrs (Partially authorized: ${approvedPermissionMins} mins authorized, ${unauthorizedMins} mins unauthorized)';
        } else {
          status = 'Insufficient hours';
          notes = 'Worked ${hours.toStringAsFixed(1)} hrs (Insufficient hours, ${shortfallMins} mins unauthorized)';
        }
      }
    }

    final toSave = record.copyWith(
      employeeUuid: resolvedUuid,
      time: inTime,
      checkInTime: inTime,
      status: status,
      notes: notes,
      totalHours: hours,
      markedAt: record.markedAt.isNotEmpty ? record.markedAt : DateTime.now().toIso8601String(),
    );

    final empCode = record.employeeCode.trim().toUpperCase();
    if (empCode.isNotEmpty) {
      _localMemoryCache['${empCode}_${record.date}'] = toSave;
      _localMemoryCache['${empCode}_${_normalizeDateKey(record.date)}'] = toSave;
    }
    _localMemoryCache['${record.employeeId}_${record.date}'] = toSave;

    try {
      final key = empCode.isNotEmpty ? empCode : record.employeeId.toString();
      final docId = '${key}_${record.date.replaceAll('-', '')}';
      await _recordsRef.doc(docId).set(
        toSave.toMap(),
        SetOptions(merge: true),
      );
      // If code is available, also ensure clean sync to the intDocId ONLY if it belongs to this employee
      final intDocId = '${record.employeeId}_${record.date.replaceAll('-', '')}';
      if (empCode.isNotEmpty && docId != intDocId) {
        final existingIntDoc = await _recordsRef.doc(intDocId).get();
        if (!existingIntDoc.exists || (existingIntDoc.data()?['employee_code'] ?? '') == empCode) {
          await _recordsRef.doc(intDocId).set(toSave.toMap(), SetOptions(merge: true));
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> unmarkAttendance({
    required int employeeId,
    required String date,
  }) async {
    final normDate = _normalizeDateKey(date);
    final emp = await _getEmployeeById(employeeId);
    final empCode = emp?.employeeId.trim().toUpperCase() ?? '';

    _localMemoryCache.remove('${employeeId}_$date');
    _localMemoryCache.remove('${employeeId}_$normDate');
    if (empCode.isNotEmpty) {
      _localMemoryCache.remove('${empCode}_$date');
      _localMemoryCache.remove('${empCode}_$normDate');
    }
    try {
      if (empCode.isNotEmpty) {
        await _recordsRef.doc('${empCode}_${normDate.replaceAll('-', '')}').delete();
        await _recordsRef.doc('${empCode}_${date.replaceAll('-', '')}').delete();
      }
      await _recordsRef.doc('${employeeId}_${normDate.replaceAll('-', '')}').delete();
      await _recordsRef.doc('${employeeId}_${date.replaceAll('-', '')}').delete();

      final allSnap = await _recordsRef.get();
      for (final doc in allSnap.docs) {
        final data = doc.data();
        final docEmpId = data['employee_id'] is int ? data['employee_id'] : int.tryParse(data['employee_id']?.toString() ?? '');
        final docEmpCode = (data['employee_code'] ?? data['employee_id'] ?? '').toString().trim().toUpperCase();
        final docDate = (data['date'] ?? '').toString();
        final normDocDate = _normalizeDateKey(docDate);

        // Strict isolation: never delete another employee's record
        if (empCode.isNotEmpty && docEmpCode.isNotEmpty && docEmpCode != empCode) {
          continue;
        }

        if ((docEmpId == employeeId || (empCode.isNotEmpty && docEmpCode == empCode)) &&
            (docDate == date || docDate == normDate || normDocDate == normDate)) {
          await doc.reference.delete();
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> logAttendanceAttempt({required int employeeId, required String employeeName, required String date, required String time, required String verificationStatus, required double similarityScore, required String message}) async {
    try {
      final emp = await _getEmployeeById(employeeId);
      await _attemptsRef.add({
        'employee_id': employeeId,
        'employee_uuid': emp?.employeeUuid.trim() ?? '',
        'employee_code': emp?.employeeId.trim().toUpperCase() ?? '',
        'employee_name': employeeName,
        'date': date,
        'time': time,
        'verification_status': verificationStatus,
        'similarity_score': similarityScore,
        'message': message,
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  @override
  Future<List<Map<String, dynamic>>> getAttendanceAttempts() async {
    try {
      final snap = await _attemptsRef.orderBy('created_at', descending: true).limit(100).get();
      return snap.docs.map((d) => d.data()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _getApprovedPermissions(int employeeId, String date, {String? employeeCode}) async {
    try {
      final snap = await _firestore
          .collection('permission_requests')
          .get();

      final normTargetDate = _normalizeDateKey(date);
      final List<Map<String, dynamic>> approved = [];
      for (final doc in snap.docs) {
        final data = doc.data();
        final rawDate = data['date'];
        DateTime? docDate;
        if (rawDate is Timestamp) {
          docDate = rawDate.toDate();
        } else if (rawDate is DateTime) {
          docDate = rawDate;
        } else if (rawDate is String) {
          docDate = DateTime.tryParse(rawDate);
        }
        final docDateStr = docDate != null
            ? '${docDate.year}-${docDate.month.toString().padLeft(2, '0')}-${docDate.day.toString().padLeft(2, '0')}'
            : (rawDate ?? '').toString();
        final normDocDate = _normalizeDateKey(docDateStr);

        final docEmpIdRaw = data['employee_id'];
        final docEmpIdNum = docEmpIdRaw is int
            ? docEmpIdRaw
            : (int.tryParse(docEmpIdRaw?.toString() ?? '') ?? 0);
        final docEmpCode = (data['employee_code'] ?? data['employee_id'] ?? '').toString().trim().toUpperCase();
        final statusStr = (data['status'] ?? '').toString().toLowerCase();

        final isDateMatch = normDocDate == normTargetDate ||
            docDateStr == date ||
            docDateStr.startsWith(date) ||
            docDateStr.contains(date) ||
            (rawDate != null && rawDate.toString().contains(date));
        final isEmpMatch = (employeeId != 0 && docEmpIdNum == employeeId) ||
            data['employee_id']?.toString() == employeeId.toString() ||
            (employeeCode != null && employeeCode.isNotEmpty && docEmpCode == employeeCode.toUpperCase());

        if (isDateMatch && isEmpMatch && statusStr == 'approved') {
          approved.add(data);
        }
      }
      return approved;
    } catch (_) {
      return [];
    }
  }

  Future<int> _getApprovedPermissionMinutes(int employeeId, String date) async {
    final permissions = await _getApprovedPermissions(employeeId, date);
    int total = 0;
    for (final p in permissions) {
      total += (p['duration_minutes'] as num?)?.toInt() ?? 0;
    }
    return total;
  }

  bool _isOdRecord(AttendanceRecord rec) {
    return rec.sessions.any((s) => s.isOd || s.type.toLowerCase() == 'od' || s.checkInMethod.toLowerCase().contains('od')) ||
        rec.notes.toLowerCase().contains('on duty') ||
        rec.verificationStatus.toLowerCase().contains('od') ||
        rec.checkInVerificationStatus.toLowerCase().contains('od');
  }

  Future<Employee?> _getEmployeeById(dynamic employeeIdentifier) async {
    if (employeeIdentifier == null) return null;
    final idStr = employeeIdentifier.toString().trim();
    if (idStr.isEmpty || idStr == '0') return null;

    final idUpper = idStr.toUpperCase();
    // Treat as explicit string code if it contains a non-digit character
    final isStringCode = idStr.contains(RegExp(r'[^0-9]'));
    // Strict integer parse — no digit-stripping to avoid cross-code collisions
    final idNum = isStringCode ? 0 : (int.tryParse(idStr) ?? 0);

    try {
      final now = DateTime.now();
      List<Map<String, dynamic>> employeeDocs;
      if (_cachedEmployeeDocs != null &&
          _cachedEmployeeDocsTime != null &&
          now.difference(_cachedEmployeeDocsTime!).inMinutes < 5) {
        employeeDocs = _cachedEmployeeDocs!;
      } else {
        final snap = await _firestore.collection('employees').get();
        employeeDocs = snap.docs.map((doc) {
          final data = Map<String, dynamic>.from(doc.data());
          data['__doc_id'] = doc.id.trim();
          return data;
        }).toList();
        _cachedEmployeeDocs = employeeDocs;
        _cachedEmployeeDocsTime = now;
      }

      for (final data in employeeDocs) {
        final uuidStr = (data['employee_uuid'] ?? '').toString().trim();
        final docId = (data['__doc_id'] ?? '').toString();
        final docIdUpper = docId.toUpperCase();
        final codeStr = (data['employee_code'] ?? data['employee_id'] ?? '').toString().trim().toUpperCase();
        final dataId = data['id'] is int ? data['id'] as int : (int.tryParse(data['id']?.toString() ?? '') ?? 0);

        // 0. Canonical employee_uuid match (highest priority)
        if (uuidStr.isNotEmpty && uuidStr == idStr) {
          return Employee.fromMap(data);
        }

        // 1. String code / doc ID exact match (primary — uniquely identifies an employee)
        if (docIdUpper == idUpper || codeStr == idUpper) {
          return Employee.fromMap(data);
        }

        // Do not fall back to integer matching when caller used a string code
        if (isStringCode) continue;

        // 2. Stored integer ID match
        if (dataId > 0 && dataId == idNum) {
          return Employee.fromMap(data);
        }
      }
    } catch (e, stackTrace) {
      debugPrint('Employee lookup failed for identifier $employeeIdentifier: $e\n$stackTrace');
    }
    return null;
  }

  int? _parseMinutes(String timeStr) {
    if (timeStr.trim().isEmpty) return null;
    try {
      final clean = timeStr.trim().toUpperCase();
      final isPm = clean.contains('PM');
      final isAm = clean.contains('AM');
      final digits = clean.replaceAll(RegExp(r'[^0-9:]'), '');
      final parts = digits.split(':').where((p) => p.trim().isNotEmpty).toList();
      if (parts.isNotEmpty) {
        int? hours = int.tryParse(parts[0]);
        if (hours == null) return null;
        final minutes = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
        if (isPm && hours < 12) hours += 12;
        if (isAm && hours == 12) hours = 0;
        return hours * 60 + minutes;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> recalculateAttendanceForDate(int employeeId, String date) async {
    try {
      final normDate = _normalizeDateKey(date);
      final dmyDate = () {
        final parts = normDate.split('-');
        if (parts.length == 3 && parts[0].length == 4) {
          return '${parts[2]}-${parts[1]}-${parts[0]}';
        }
        return normDate;
      }();

      final AttendanceRecord? record = await getAttendanceRecordForDate(employeeId, date);
      if (record == null) return;

      final inTime = record.effectiveCheckInTime.trim();
      if (inTime.isEmpty) return;

      final Employee? employee = await _getEmployeeById(employeeId);
      final empCode = employee?.employeeId.trim().toUpperCase() ?? record.employeeCode.trim().toUpperCase();

      // Find all existing matching Firestore documents for this employee & date to update them all
      final matchingDocs = <DocumentReference<Map<String, dynamic>>>[];
      try {
        final List<QueryDocumentSnapshot<Map<String, dynamic>>> empSnapDocs = [];
        if (employeeId != 0) {
          final idSnap = await _recordsRef.where('employee_id', isEqualTo: employeeId).get();
          empSnapDocs.addAll(idSnap.docs);
        }
        if (empCode.isNotEmpty) {
          final codeSnap = await _recordsRef.where('employee_code', isEqualTo: empCode).get();
          for (final cd in codeSnap.docs) {
            if (!empSnapDocs.any((d) => d.id == cd.id)) {
              empSnapDocs.add(cd);
            }
          }
        }
        for (final d in empSnapDocs) {
          final dData = d.data();
          final dEmpId = _extractDocEmpId(dData);
          final dEmpCode = _extractDocEmpCode(dData);
          final dDate = (dData['date'] ?? '').toString();
          final dNormDate = _normalizeDateKey(dDate);

          final matchesEmp = (employeeId != 0 && dEmpId == employeeId) ||
              (empCode.isNotEmpty && (dEmpCode == empCode || d.id.startsWith('${empCode}_') || d.id.startsWith('$empCode-'))) ||
              d.id.startsWith('${employeeId}_');
          final matchesDate = dNormDate == normDate ||
              dDate == date ||
              dDate == dmyDate ||
              d.id.contains(normDate.replaceAll('-', '')) ||
              d.id.contains(dmyDate);

          if (matchesEmp && matchesDate) {
            matchingDocs.add(d.reference);
          }
        }
      } catch (_) {}

      Future<void> saveToAllKeys(AttendanceRecord toSave) async {
        final docKeys = <String>{
          '${employeeId}_${normDate.replaceAll('-', '')}',
          '${employeeId}_$normDate',
          '${employeeId}_$dmyDate',
          '${employeeId}_$date',
          if (empCode.isNotEmpty) ...[
            '${empCode}_${normDate.replaceAll('-', '')}',
            '${empCode}_$normDate',
            '${empCode}_$dmyDate',
            '${empCode}_$date',
          ],
        };

        final map = toSave.toMap();
        for (final key in docKeys) {
          await _recordsRef.doc(key).set(map, SetOptions(merge: true));
          _localMemoryCache[key] = toSave;
        }
        for (final ref in matchingDocs) {
          await ref.set(map, SetOptions(merge: true));
        }
        _localMemoryCache['${employeeId}_$normDate'] = toSave;
        _localMemoryCache['${employeeId}_$date'] = toSave;
        _localMemoryCache['${employeeId}_$dmyDate'] = toSave;
        if (empCode.isNotEmpty) {
          _localMemoryCache['${empCode}_$normDate'] = toSave;
          _localMemoryCache['${empCode}_$date'] = toSave;
          _localMemoryCache['${empCode}_$dmyDate'] = toSave;
        }
      }

      if (_isOdRecord(record) && record.checkOutTime.trim().isEmpty) {
        final activeOdStatus = 'On Duty';
        final updatedRec = record.copyWith(
          status: activeOdStatus,
          notes: record.notes.isNotEmpty ? record.notes : 'On Duty Active',
        );
        await saveToAllKeys(updatedRec);
        return;
      }

      final isWeeklyOff = _isWeeklyOffDay(employee, date);
      final isDynamic = employee?.isDynamicEmployee ?? false;
      final settings = await getAttendanceSettings();
      final approvedPermissions = await _getApprovedPermissions(
        employeeId,
        date,
        employeeCode: employee?.employeeId ?? record.employeeCode,
      );

      int maxApprovedToMinutes = -1;
      int totalApprovedMins = 0;
      for (final p in approvedPermissions) {
        final toStr = (p['to_time'] ?? '').toString();
        final dur = (p['duration_minutes'] as num?)?.toInt() ?? 0;
        totalApprovedMins += dur;
        final toMins = _parseMinutes(toStr);
        if (toMins != null && toMins > maxApprovedToMinutes) {
          maxApprovedToMinutes = toMins;
        }
      }

      final String schedIn = employee?.inTime.trim() ?? '';
      final scheduledMinutes = schedIn.isNotEmpty ? _parseMinutes(schedIn) : null;
      final checkInMinutes = _parseMinutes(inTime);

      String newStatus = record.status;
      String newNotes = record.notes;

      if (isDynamic || isWeeklyOff || scheduledMinutes == null || checkInMinutes == null) {
        if (record.checkOutTime.trim().isEmpty) {
          newStatus = 'Present';
          newNotes = isWeeklyOff ? 'Weekly off attendance' : 'Flexible schedule';
        } else {
          final checkOutTime = record.checkOutTime.trim();
          double hours = record.sessions.isNotEmpty
              ? AttendanceRecord.calculateNonOverlappingDurationHours(record.sessions)
              : 0.0;
          if (hours == 0.0 && record.totalHours > 0) {
            hours = record.totalHours;
          }
          if (hours == 0.0) {
            final outMinutes = _parseMinutes(checkOutTime);
            if (outMinutes != null && checkInMinutes != null && outMinutes > checkInMinutes) {
              hours = double.parse(((outMinutes - checkInMinutes) / 60.0).toStringAsFixed(2));
            }
          }

          if (isWeeklyOff) {
            newStatus = 'Completed';
            newNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Weekly off attendance)';
          } else {
            final requiredHours = (employee?.requiredWorkingHours ?? 0) > 0
                ? employee!.requiredWorkingHours
                : 9.0;
            final shortfallHours = (requiredHours - hours).clamp(0, requiredHours);
            final shortfallMins = (shortfallHours * 60).ceil();

            if (shortfallMins == 0 || totalApprovedMins >= shortfallMins) {
              newStatus = 'Completed';
              newNotes = totalApprovedMins > 0
                  ? 'Worked ${hours.toStringAsFixed(1)} hrs (Permission Authorized)'
                  : 'Worked ${hours.toStringAsFixed(1)} hrs (Completed shift)';
            } else {
              newStatus = 'Insufficient hours';
              newNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Insufficient hours)';
            }
          }

          final updatedRec = record.copyWith(
            status: newStatus,
            notes: newNotes,
            totalHours: hours,
          );
          await saveToAllKeys(updatedRec);
          return;
        }
      } else {
        int effectiveAllowedMinutes = scheduledMinutes + settings.gracePeriodMinutes;
        if (maxApprovedToMinutes > 0) {
          if (maxApprovedToMinutes + settings.gracePeriodMinutes > effectiveAllowedMinutes) {
            effectiveAllowedMinutes = maxApprovedToMinutes + settings.gracePeriodMinutes;
          }
        } else if (totalApprovedMins > 0) {
          effectiveAllowedMinutes = scheduledMinutes + totalApprovedMins + settings.gracePeriodMinutes;
        }

        final netUnauthorizedDelay = checkInMinutes - effectiveAllowedMinutes;

        if (record.checkOutTime.trim().isEmpty) {
          if (netUnauthorizedDelay <= 0) {
            newStatus = 'Present';
            newNotes = (totalApprovedMins > 0 || maxApprovedToMinutes > 0)
                ? 'Present (Authorized Permission)'
                : 'On time';
          } else {
            newStatus = 'Late';
            newNotes = (totalApprovedMins > 0 || maxApprovedToMinutes > 0)
                ? 'Late = $netUnauthorizedDelay mins unauthorized after permission'
                : 'Late = $netUnauthorizedDelay minutes';
          }
        } else {
          final checkOutTime = record.checkOutTime.trim();
          double hours = record.sessions.isNotEmpty
              ? AttendanceRecord.calculateNonOverlappingDurationHours(record.sessions)
              : 0.0;
          if (hours == 0.0 && record.totalHours > 0) {
            hours = record.totalHours;
          }
          if (hours == 0.0) {
            final outMinutes = _parseMinutes(checkOutTime);
            if (outMinutes != null && checkInMinutes != null && outMinutes > checkInMinutes) {
              hours = double.parse(((outMinutes - checkInMinutes) / 60.0).toStringAsFixed(2));
            }
          }

          final requiredHours = (employee?.requiredWorkingHours ?? 0) > 0
              ? employee!.requiredWorkingHours
              : 9.0;
          final shortfallHours = (requiredHours - hours).clamp(0, requiredHours);
          final shortfallMins = (shortfallHours * 60).ceil();

          if (netUnauthorizedDelay <= 0) {
            if (shortfallMins == 0 || totalApprovedMins >= shortfallMins) {
              newStatus = 'Completed';
              newNotes = totalApprovedMins > 0
                  ? 'Worked ${hours.toStringAsFixed(1)} hrs (Permission Authorized)'
                  : 'Worked ${hours.toStringAsFixed(1)} hrs (Completed shift)';
            } else {
              newStatus = 'Insufficient hours';
              newNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Insufficient hours)';
            }
          } else {
            newStatus = 'Late';
            newNotes = 'Worked ${hours.toStringAsFixed(1)} hrs (Late: $netUnauthorizedDelay mins)';
          }

          final updatedRec = record.copyWith(
            status: newStatus,
            notes: newNotes,
            totalHours: hours,
          );
          await saveToAllKeys(updatedRec);
          return;
        }
      }

      final updatedRec = record.copyWith(
        status: newStatus,
        notes: newNotes,
      );
      await saveToAllKeys(updatedRec);
    } catch (_) {}
  }

  @override
  Future<void> recordLocationInterruption({
    required int employeeId,
    required String date,
    required String startTime,
    String? endTime,
    String reason = 'Location services unavailable',
  }) async {
    try {
      final normDate = _normalizeDateKey(date);
      final existingRecord = await getAttendanceRecordForDate(employeeId, date);
      final emp = await _getEmployeeById(employeeId);
      final empCode = emp?.employeeId.trim().toUpperCase() ?? existingRecord?.employeeCode.trim().toUpperCase() ?? '';
      final employeeName = emp?.fullName ?? existingRecord?.employeeName ?? 'Employee $employeeId';

      final interruptionEntry = <String, dynamic>{
        'start_time': startTime,
        if (endTime != null && endTime.trim().isNotEmpty) 'end_time': endTime.trim(),
        'reason': reason,
        'recorded_at': DateTime.now().toIso8601String(),
      };

      if (existingRecord != null) {
        final List<Map<String, dynamic>> updatedInterruptions = List<Map<String, dynamic>>.from(existingRecord.locationInterruptions);
        final matchIdx = updatedInterruptions.indexWhere((it) => it['start_time'] == startTime);
        if (matchIdx != -1) {
          if (endTime != null && endTime.trim().isNotEmpty) {
            updatedInterruptions[matchIdx] = {
              ...updatedInterruptions[matchIdx],
              'end_time': endTime.trim(),
              'reason': reason,
              'recovered_at': DateTime.now().toIso8601String(),
            };
          }
        } else {
          updatedInterruptions.add(interruptionEntry);
        }

        final updatedRec = existingRecord.copyWith(
          locationInterruptions: updatedInterruptions,
        );

        final docKeys = <String>{
          '${employeeId}_${normDate.replaceAll('-', '')}',
          '${employeeId}_$normDate',
          '${employeeId}_$date',
          if (empCode.isNotEmpty) ...[
            '${empCode}_${normDate.replaceAll('-', '')}',
            '${empCode}_$normDate',
            '${empCode}_$date',
          ],
        };

        final toSaveMap = updatedRec.toMap();
        for (final k in docKeys) {
          await _recordsRef.doc(k).set(toSaveMap, SetOptions(merge: true));
          _localMemoryCache[k] = updatedRec;
        }
      }

      await logAttendanceAttempt(
        employeeId: employeeId,
        employeeName: employeeName,
        date: date,
        time: endTime != null && endTime.trim().isNotEmpty ? endTime.trim() : startTime,
        verificationStatus: (endTime != null && endTime.trim().isNotEmpty) ? 'Location Recovered' : 'Location Interrupted',
        similarityScore: 1.0,
        message: (endTime != null && endTime.trim().isNotEmpty)
            ? 'Location services restored at $endTime (interrupted: $startTime - $endTime)'
            : 'Location services became unavailable at $startTime ($reason)',
      );
    } catch (_) {}
  }

  @override
  Future<void> clearAllAttendanceRecords() async {
    _localMemoryCache.clear();
    try {
      final recordsSnap = await _recordsRef.get();
      for (final doc in recordsSnap.docs) {
        await doc.reference.delete();
      }
      final attemptsSnap = await _attemptsRef.get();
      for (final doc in attemptsSnap.docs) {
        await doc.reference.delete();
      }
    } catch (_) {}
  }
}

