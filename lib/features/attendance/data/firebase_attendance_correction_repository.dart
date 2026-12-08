import 'package:cloud_firestore/cloud_firestore.dart';
import '../domain/attendance_correction_repository.dart';
import '../domain/attendance_correction_request.dart';
import '../domain/attendance_record.dart';

class FirebaseAttendanceCorrectionRepository implements AttendanceCorrectionRepository {
  final FirebaseFirestore _firestore;

  FirebaseAttendanceCorrectionRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _requestsRef =>
      _firestore.collection('attendance_correction_requests');
  CollectionReference<Map<String, dynamic>> get _recordsRef =>
      _firestore.collection('attendance_records');
  CollectionReference<Map<String, dynamic>> get _attemptsRef =>
      _firestore.collection('attendance_attempts');

  bool _matchesCorrectionTarget(
    Map<String, dynamic> data,
    AttendanceCorrectionRequest request,
  ) {
    final reqUuid = request.employeeUuid.trim();
    final docUuid = (data['employee_uuid'] ?? '').toString().trim();
    if (reqUuid.isNotEmpty && docUuid.isNotEmpty) {
      return reqUuid == docUuid;
    }

    final reqCode = request.employeeCode.trim().toUpperCase();
    final docCode = (data['employee_code'] ?? '').toString().trim().toUpperCase();
    if (reqCode.isNotEmpty && docCode.isNotEmpty) {
      if (reqCode == docCode) return true;
      final reqPrefix = reqCode.replaceAll(RegExp(r'[^A-Z]'), '');
      final docPrefix = docCode.replaceAll(RegExp(r'[^A-Z]'), '');
      if (reqPrefix.isNotEmpty && docPrefix.isNotEmpty && reqPrefix != docPrefix) {
        return false;
      }
      final reqDigits = reqCode.replaceAll(RegExp(r'\D'), '');
      final docDigits = docCode.replaceAll(RegExp(r'\D'), '');
      return reqDigits.isNotEmpty && reqDigits == docDigits;
    }
    return true;
  }

  @override
  Future<void> submitRequest(AttendanceCorrectionRequest request) async {
    final normDate = request.date.replaceAll('-', '');
    final identityKey = request.employeeUuid.trim().isNotEmpty
        ? request.employeeUuid.trim()
        : (request.employeeCode.trim().isNotEmpty
            ? request.employeeCode.trim().toUpperCase()
            : request.employeeId.toString());
    final docId = '${identityKey}_${normDate}_correction';
    await _requestsRef.doc(docId).set(request.toMap(), SetOptions(merge: true));
  }

  @override
  Stream<List<AttendanceCorrectionRequest>> watchPendingRequests() {
    return _requestsRef
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((snap) => snap.docs
            .map((doc) => AttendanceCorrectionRequest.fromMap(doc.data(), doc.id))
            .toList());
  }

  @override
  Stream<List<AttendanceCorrectionRequest>> watchEmployeeRequests(int employeeId) {
    return _requestsRef
        .where('employee_id', isEqualTo: employeeId)
        .snapshots()
        .map((snap) => snap.docs
            .map((doc) => AttendanceCorrectionRequest.fromMap(doc.data(), doc.id))
            .toList());
  }

  @override
  Future<void> approveAndReopenShift({
    required AttendanceCorrectionRequest request,
    required String resumedCheckInTime,
    String? finalCheckOutTime,
    String? adminComment,
    String? reviewedBy,
  }) async {
    final normDate = request.date.replaceAll('-', '');
    final empCode = request.employeeCode.trim().isNotEmpty
        ? request.employeeCode.trim().toUpperCase()
        : request.employeeId.toString();

    // 1. Locate Attendance Record doc (canonical UUID -> employee_code -> safe legacy)
    DocumentSnapshot<Map<String, dynamic>>? recordSnap;
    if (request.employeeUuid.trim().isNotEmpty) {
      final uuidSnap = await _recordsRef
          .where('employee_uuid', isEqualTo: request.employeeUuid.trim())
          .get();
      for (final d in uuidSnap.docs) {
        final dDate = (d.data()['date'] ?? '').toString();
        if (dDate.replaceAll('-', '') == normDate || dDate == request.date) {
          recordSnap = d;
          break;
        }
      }
    }
    if (recordSnap == null && request.employeeCode.trim().isNotEmpty) {
      final codeDoc = await _recordsRef.doc('${empCode}_$normDate').get();
      if (codeDoc.exists && _matchesCorrectionTarget(codeDoc.data() ?? const {}, request)) {
        recordSnap = codeDoc;
      }
    }
    if (recordSnap == null) {
      final legacyDoc = await _recordsRef.doc('${request.employeeId}_$normDate').get();
      if (legacyDoc.exists && _matchesCorrectionTarget(legacyDoc.data() ?? const {}, request)) {
        recordSnap = legacyDoc;
      }
    }
    if (recordSnap == null) {
      final querySnap = await _recordsRef
          .where('employee_id', isEqualTo: request.employeeId)
          .get();
      for (final d in querySnap.docs) {
        final dData = d.data();
        if (!_matchesCorrectionTarget(dData, request)) continue;
        final dDate = (dData['date'] ?? '').toString();
        if (dDate.replaceAll('-', '') == normDate || dDate == request.date) {
          recordSnap = d;
          break;
        }
      }
    }

    if (recordSnap != null && recordSnap.exists) {
      final data = recordSnap.data()!;
      final currentRecord = AttendanceRecord.fromMap(data);
      List<AttendanceSession> sessions = List.from(currentRecord.effectiveSessions);

      // Complete session 1 at the accidental check-out time
      if (sessions.isNotEmpty) {
        sessions[0] = sessions[0].copyWith(checkOutTime: request.accidentalCheckOutTime);
      }

      // Add Break Session (type 'lunch' or 'tea_break' so it is excluded from office work hours)
      final isLunch = request.activityType.toLowerCase().contains('lunch');
      final breakType = isLunch ? 'lunch' : 'tea_break';
      final breakStartTime = request.startTime.isNotEmpty ? request.startTime : request.accidentalCheckOutTime;
      
      int breakMinutes = 0;
      final bInM = AttendanceSession.parseTimeToMinutes(breakStartTime);
      final bOutM = AttendanceSession.parseTimeToMinutes(resumedCheckInTime);
      if (bInM != null && bOutM != null) {
        breakMinutes = bOutM - bInM;
        if (breakMinutes < 0) breakMinutes += 1440;
      }

      sessions.add(AttendanceSession(
        id: 'session_break_${DateTime.now().millisecondsSinceEpoch}',
        type: breakType,
        checkInTime: breakStartTime,
        checkOutTime: resumedCheckInTime,
        durationMinutes: breakMinutes,
        durationHours: double.parse((breakMinutes / 60.0).toStringAsFixed(2)),
        checkInMethod: 'Correction Request',
        checkOutMethod: 'Correction Request',
        notes: 'Employee requested break: ${request.description}',
      ));

      // Add the Resumed Office Session
      final isPastDate = finalCheckOutTime != null && finalCheckOutTime.isNotEmpty;
      int resumedOfficeMins = 0;
      if (isPastDate) {
        final rInM = AttendanceSession.parseTimeToMinutes(resumedCheckInTime);
        final rOutM = AttendanceSession.parseTimeToMinutes(finalCheckOutTime);
        if (rInM != null && rOutM != null) {
          resumedOfficeMins = rOutM - rInM;
          if (resumedOfficeMins < 0) resumedOfficeMins += 1440;
        }
      }

      sessions.add(AttendanceSession(
        id: 'session_office_resumed_${DateTime.now().millisecondsSinceEpoch}',
        type: 'office',
        checkInTime: resumedCheckInTime,
        checkOutTime: isPastDate ? finalCheckOutTime : '', // Empty = active session for today!
        durationMinutes: resumedOfficeMins,
        durationHours: double.parse((resumedOfficeMins / 60.0).toStringAsFixed(2)),
        checkInMethod: 'Admin Reopen',
        checkOutMethod: isPastDate ? 'Admin Finalized' : '',
        checkInVerificationStatus: 'Admin Verified',
      ));

      // Calculate total daily hours from completed office sessions
      double totalHours = 0.0;
      for (final s in sessions) {
        if (s.isCompleted && s.isOffice) {
          totalHours += s.effectiveDurationHours;
        }
      }

      final existingNotes = currentRecord.notes;
      final auditNote = 'Admin Reopened Shift: [${request.activityType} ($breakStartTime - $resumedCheckInTime)]';
      final updatedNotes = existingNotes.isNotEmpty ? '$existingNotes | $auditNote' : auditNote;

      final updatedRecord = currentRecord.copyWith(
        checkOutTime: isPastDate ? finalCheckOutTime : '',
        status: isPastDate ? (totalHours >= 8.0 ? 'Present' : 'Insufficient hours') : 'Present',
        totalHours: double.parse(totalHours.toStringAsFixed(2)),
        sessions: sessions,
        notes: updatedNotes,
      );

      final mapToSave = updatedRecord.toMap();

      // Write to primary record reference
      await recordSnap.reference.set(mapToSave, SetOptions(merge: true));

      // Keep code-keyed alias synced when it belongs to the same employee
      if (request.employeeCode.trim().isNotEmpty &&
          recordSnap.reference.id != '${empCode}_$normDate') {
        await _recordsRef
            .doc('${empCode}_$normDate')
            .set(mapToSave, SetOptions(merge: true));
      }
      if (currentRecord.employeeCode.trim().isNotEmpty &&
          currentRecord.employeeCode.trim().toUpperCase() != empCode &&
          recordSnap.reference.id != '${currentRecord.employeeCode.trim().toUpperCase()}_$normDate') {
        await _recordsRef
            .doc('${currentRecord.employeeCode.trim().toUpperCase()}_$normDate')
            .set(mapToSave, SetOptions(merge: true));
      }

      // Only update legacy numeric doc if it ALREADY belongs to this employee
      final legacyRef = _recordsRef.doc('${request.employeeId}_$normDate');
      if (recordSnap.reference.id != legacyRef.id) {
        final legacySnap = await legacyRef.get();
        if (legacySnap.exists && _matchesCorrectionTarget(legacySnap.data() ?? const {}, request)) {
          await legacyRef.set(mapToSave, SetOptions(merge: true));
        }
      }

      // Write audit log to attendance_attempts
      await _attemptsRef.add({
        'employee_id': request.employeeId,
        'employee_uuid': request.employeeUuid.isNotEmpty
            ? request.employeeUuid
            : currentRecord.employeeUuid,
        'employee_code': empCode,
        'employee_name': request.employeeName,
        'date': request.date,
        'action': 'ADMIN_CHECKOUT_REOPEN',
        'previous_checkout': request.accidentalCheckOutTime,
        'resumed_checkin': resumedCheckInTime,
        'reviewed_by': reviewedBy ?? 'Admin',
        'timestamp': FieldValue.serverTimestamp(),
      });
    }

    // Mark Request as approved
    await _requestsRef.doc(request.id).update({
      'status': 'approved',
      'resumed_check_in_time': resumedCheckInTime,
      'final_checkout_time': finalCheckOutTime,
      'admin_comment': adminComment ?? '',
      'reviewed_by': reviewedBy ?? 'Admin',
      'reviewed_at': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> rejectRequest({
    required String requestId,
    required String reason,
    String? reviewedBy,
  }) async {
    await _requestsRef.doc(requestId).update({
      'status': 'rejected',
      'admin_comment': reason,
      'reviewed_by': reviewedBy ?? 'Admin',
      'reviewed_at': FieldValue.serverTimestamp(),
    });
  }
}
