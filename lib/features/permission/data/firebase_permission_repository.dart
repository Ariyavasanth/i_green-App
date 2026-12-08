import 'package:cloud_firestore/cloud_firestore.dart';

import '../domain/permission_balance.dart';
import '../domain/permission_enums.dart';
import '../domain/permission_policy.dart';
import '../domain/permission_repository.dart';
import '../domain/permission_request.dart';
import '../../attendance/data/firebase_attendance_repository.dart';

/// Full Firebase implementation for PermissionRepository.
class FirebasePermissionRepository implements PermissionRepository {
  FirebasePermissionRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _requestsRef =>
      _firestore.collection('permission_requests');

  CollectionReference<Map<String, dynamic>> get _settingsRef =>
      _firestore.collection('permission_settings');

  @override
  Future<PermissionPolicy> getPermissionPolicy() async {
    try {
      final doc = await _settingsRef.doc('policy').get();
      if (doc.exists && doc.data() != null) {
        return PermissionPolicy.fromMap(doc.data()!);
      }
    } catch (_) {}
    return const PermissionPolicy();
  }

  @override
  Future<void> updatePermissionPolicy(PermissionPolicy policy) async {
    try {
      await _settingsRef.doc('policy').set(policy.toMap(), SetOptions(merge: true));
    } catch (_) {}
  }

  Future<String> _resolveEmployeeUuid({
    required int employeeId,
    String employeeUuid = '',
    String employeeCode = '',
  }) async {
    final existing = employeeUuid.trim();
    if (existing.isNotEmpty) return existing;
    try {
      final code = employeeCode.trim().toUpperCase();
      if (code.isNotEmpty) {
        final s = await _firestore
            .collection('employees')
            .where('employee_code', isEqualTo: code)
            .limit(1)
            .get();
        if (s.docs.isNotEmpty) {
          return (s.docs.first.data()['employee_uuid'] ?? '').toString().trim();
        }
      }
      if (employeeId != 0) {
        final s = await _firestore
            .collection('employees')
            .where('id', isEqualTo: employeeId)
            .limit(1)
            .get();
        if (s.docs.isNotEmpty) {
          return (s.docs.first.data()['employee_uuid'] ?? '').toString().trim();
        }
      }
    } catch (_) {}
    return '';
  }

  @override
  Future<PermissionBalance> getPermissionBalance(
    int employeeId,
    DateTime date, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    final policy = await getPermissionPolicy();
    final all = await getEmployeeRequests(
      employeeId,
      employeeUuid: employeeUuid,
      employeeCode: employeeCode,
    );
    
    final targetMonthYear = '${date.year}-${date.month.toString().padLeft(2, '0')}';
    final targetDateStr = date.toIso8601String().split('T').first;

    final dailyLimitMins = (policy.dailyLimitHours * 60).round();
    final monthlyLimitMins = (policy.monthlyLimitHours * 60).round();

    final activeDaysInMonth = <String>{};
    bool hasActiveRequestToday = false;

    for (final req in all) {
      if (req.status == PermissionStatus.rejected || req.status == PermissionStatus.cancelled) {
        continue;
      }
      final reqDateStr = req.date.toIso8601String().split('T').first;
      final reqMonthYear = '${req.date.year}-${req.date.month.toString().padLeft(2, '0')}';

      if (reqMonthYear == targetMonthYear) {
        activeDaysInMonth.add(reqDateStr);
      }
      if (reqDateStr == targetDateStr) {
        hasActiveRequestToday = true;
      }
    }

    // Applying on any given day automatically exhausts the full daily quota (2 hours / 120 mins)
    final monthUsed = activeDaysInMonth.length * dailyLimitMins;
    final todayUsed = hasActiveRequestToday ? dailyLimitMins : 0;

    return PermissionBalance(
      employeeId: employeeId,
      month: date,
      monthlyLimitMinutes: monthlyLimitMins,
      monthlyUsedMinutes: monthUsed,
      todayLimitMinutes: dailyLimitMins,
      todayUsedMinutes: todayUsed,
    );
  }

  bool _matchesPermissionTarget(
    PermissionRequest req, {
    int? employeeId,
    String targetUuid = '',
    String targetCode = '',
    int? docEmpIdNum,
    dynamic docRawEmpId,
  }) {
    final reqUuid = req.employeeUuid.trim();
    if (targetUuid.isNotEmpty && reqUuid.isNotEmpty) {
      return reqUuid == targetUuid;
    }

    final reqCode = req.employeeCode.trim().toUpperCase();
    if (targetCode.isNotEmpty && reqCode.isNotEmpty) {
      if (reqCode == targetCode) return true;
      final tPrefix = targetCode.replaceAll(RegExp(r'[^A-Z]'), '');
      final rPrefix = reqCode.replaceAll(RegExp(r'[^A-Z]'), '');
      if (tPrefix.isNotEmpty && rPrefix.isNotEmpty && tPrefix != rPrefix) {
        return false;
      }
      final tDigits = targetCode.replaceAll(RegExp(r'\D'), '');
      final rDigits = reqCode.replaceAll(RegExp(r'\D'), '');
      return tDigits.isNotEmpty && tDigits == rDigits;
    }

    if (employeeId != null && employeeId != 0) {
      return req.employeeId == employeeId ||
          (docEmpIdNum != null && docEmpIdNum == employeeId) ||
          (docRawEmpId != null && docRawEmpId.toString() == employeeId.toString());
    }

    // Never match arbitrary docs if a canonical UUID or code filter was supplied
    // without an explicit match or positive integer ID fallback.
    if (targetUuid.isNotEmpty || targetCode.isNotEmpty) {
      return false;
    }
    return true;
  }

  @override
  Future<List<PermissionRequest>> getEmployeeRequests(
    int employeeId, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    try {
      final targetUuid = (employeeUuid ?? '').trim();
      final targetCode = (employeeCode ?? '').trim().toUpperCase();
      final snapshot = await _requestsRef.get();
      final list = <PermissionRequest>[];
      for (final doc in snapshot.docs) {
        final data = Map<String, dynamic>.from(doc.data());
        if (data['id'] == null) {
          final parsedId = int.tryParse(doc.id.replaceAll(RegExp(r'\D'), ''));
          data['id'] = parsedId ?? (doc.id.hashCode & 0x7FFFFFFF);
        }
        final req = PermissionRequest.fromMap(data);
        final docEmpIdRaw = data['employee_id'];
        final docEmpIdNum = docEmpIdRaw is int
            ? docEmpIdRaw
            : (int.tryParse(docEmpIdRaw?.toString() ?? '') ?? 0);

        if (_matchesPermissionTarget(
          req,
          employeeId: employeeId,
          targetUuid: targetUuid,
          targetCode: targetCode,
          docEmpIdNum: docEmpIdNum,
          docRawEmpId: docEmpIdRaw,
        )) {
          list.add(req);
        }
      }
      list.sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<PermissionRequest?> getRequestById(int id) async {
    try {
      final doc = await _requestsRef.doc(id.toString()).get();
      if (doc.exists && doc.data() != null) {
        return PermissionRequest.fromMap(doc.data()!);
      }
      final query = await _requestsRef.where('id', isEqualTo: id).limit(1).get();
      if (query.docs.isNotEmpty) {
        return PermissionRequest.fromMap(query.docs.first.data());
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> submitRequest(PermissionRequest request) async {
    final resolvedUuid = await _resolveEmployeeUuid(
      employeeId: request.employeeId,
      employeeUuid: request.employeeUuid,
      employeeCode: request.employeeCode,
    );
    // Check consecutive day restriction
    final reqDateOnly = DateTime(request.date.year, request.date.month, request.date.day);
    final all = await getEmployeeRequests(
      request.employeeId,
      employeeUuid: resolvedUuid,
      employeeCode: request.employeeCode,
    );
    for (final existing in all) {
      if (existing.id == request.id) continue;
      if (existing.status == PermissionStatus.rejected || existing.status == PermissionStatus.cancelled) continue;
      final exDateOnly = DateTime(existing.date.year, existing.date.month, existing.date.day);
      final diff = reqDateOnly.difference(exDateOnly).inDays.abs();
      if (diff == 1) {
        final dateFormatted = '${existing.date.day.toString().padLeft(2, '0')}-${existing.date.month.toString().padLeft(2, '0')}-${existing.date.year}';
        throw Exception('Permissions are not permitted on consecutive days. You already have a permission on $dateFormatted.');
      }
    }

    final newId = request.id ?? DateTime.now().millisecondsSinceEpoch;
    final reqWithId = request.copyWith(
      id: newId,
      employeeUuid: resolvedUuid.isNotEmpty ? resolvedUuid : request.employeeUuid,
    );
    try {
      await _requestsRef.doc(newId.toString()).set(reqWithId.toMap(), SetOptions(merge: true));
    } catch (e) {
      if (e is Exception && e.toString().contains('consecutive')) rethrow;
    }
  }

  @override
  Future<void> submitEmergencyRequest(PermissionRequest request) async {
    final resolvedUuid = await _resolveEmployeeUuid(
      employeeId: request.employeeId,
      employeeUuid: request.employeeUuid,
      employeeCode: request.employeeCode,
    );
    final newId = request.id ?? DateTime.now().millisecondsSinceEpoch;
    final reqWithId = request.copyWith(
      id: newId,
      employeeUuid: resolvedUuid.isNotEmpty ? resolvedUuid : request.employeeUuid,
      isEmergency: true,
    );
    try {
      await _requestsRef.doc(newId.toString()).set(reqWithId.toMap(), SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> cancelRequest(int id, String cancelledBy) async {
    try {
      await _requestsRef.doc(id.toString()).set({
        'status': PermissionStatus.cancelled.name,
        'reviewed_by': cancelledBy,
        'reviewed_at': DateTime.now().toIso8601String(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<List<PermissionRequest>> getAllRequests({
    int? employeeId,
    String? employeeUuid,
    String? employeeCode,
    String? department,
    PermissionStatus? status,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final snapshot = await _requestsRef.get();
      var list = snapshot.docs.map((doc) {
        final data = Map<String, dynamic>.from(doc.data());
        if (data['id'] == null) {
          final parsedId = int.tryParse(doc.id.replaceAll(RegExp(r'\D'), ''));
          data['id'] = parsedId ?? (doc.id.hashCode & 0x7FFFFFFF);
        }
        return PermissionRequest.fromMap(data);
      }).toList();

      final targetUuid = (employeeUuid ?? '').trim();
      final targetCode = (employeeCode ?? '').trim().toUpperCase();
      if (targetUuid.isNotEmpty || targetCode.isNotEmpty || employeeId != null) {
        list = list
            .where((r) => _matchesPermissionTarget(
                  r,
                  employeeId: employeeId,
                  targetUuid: targetUuid,
                  targetCode: targetCode,
                ))
            .toList();
      }
      if (department != null && department.isNotEmpty && department != 'All Departments') {
        list = list.where((r) => r.department == department).toList();
      }
      if (status != null) {
        list = list.where((r) => r.status == status).toList();
      }
      if (startDate != null) {
        list = list.where((r) => r.date.isAfter(startDate.subtract(const Duration(days: 1)))).toList();
      }
      if (endDate != null) {
        list = list.where((r) => r.date.isBefore(endDate.add(const Duration(days: 1)))).toList();
      }

      list.sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> approveNormalRequest(int id, String adminName, {String? comment}) async {
    try {
      final docSnap = await _requestsRef.doc(id.toString()).get();
      await _requestsRef.doc(id.toString()).set({
        'status': PermissionStatus.approved.name,
        'reviewed_by': adminName,
        'reviewed_at': DateTime.now().toIso8601String(),
        if (comment != null) 'admin_comment': comment,
      }, SetOptions(merge: true));

      if (docSnap.exists && docSnap.data() != null) {
        final data = docSnap.data()!;
        final empId = data['employee_id'] is int
            ? data['employee_id'] as int
            : (int.tryParse(data['employee_id']?.toString() ?? '') ?? 0);
        final rawDate = data['date'];
        DateTime? dt;
        if (rawDate is Timestamp) {
          dt = rawDate.toDate();
        } else if (rawDate is DateTime) {
          dt = rawDate;
        } else if (rawDate is String) {
          dt = DateTime.tryParse(rawDate);
          if (dt == null) {
            final parts = rawDate.split(RegExp(r'[-/]'));
            if (parts.length == 3) {
              if (parts[0].length == 4) {
                dt = DateTime.tryParse('${parts[0]}-${parts[1].padLeft(2, '0')}-${parts[2].padLeft(2, '0')}');
              } else if (parts[2].length == 4) {
                dt = DateTime.tryParse('${parts[2]}-${parts[1].padLeft(2, '0')}-${parts[0].padLeft(2, '0')}');
              }
            }
          }
        }
        if (empId > 0 && dt != null) {
          final dateStr = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          await FirebaseAttendanceRepository().recalculateAttendanceForDate(empId, dateStr);
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> rejectRequest(int id, String adminName, String reason) async {
    try {
      await _requestsRef.doc(id.toString()).set({
        'status': PermissionStatus.rejected.name,
        'reviewed_by': adminName,
        'reviewed_at': DateTime.now().toIso8601String(),
        'admin_comment': reason,
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> reviewEmergencyRequest(
    int id,
    String adminName, {
    required PayrollTreatment decision,
    String? comment,
  }) async {
    final isApproved = decision == PayrollTreatment.paid || decision == PayrollTreatment.lop;
    final statusStr = isApproved
        ? PermissionStatus.approved.name
        : PermissionStatus.rejected.name;

    try {
      final docSnap = await _requestsRef.doc(id.toString()).get();
      await _requestsRef.doc(id.toString()).set({
        'status': statusStr,
        'payroll_treatment': decision.name,
        'reviewed_by': adminName,
        'reviewed_at': DateTime.now().toIso8601String(),
        if (comment != null) 'admin_comment': comment,
      }, SetOptions(merge: true));

      if (isApproved && docSnap.exists && docSnap.data() != null) {
        final data = docSnap.data()!;
        final empId = data['employee_id'] is int
            ? data['employee_id'] as int
            : (int.tryParse(data['employee_id']?.toString() ?? '') ?? 0);
        final rawDate = data['date'];
        DateTime? dt;
        if (rawDate is Timestamp) {
          dt = rawDate.toDate();
        } else if (rawDate is DateTime) {
          dt = rawDate;
        } else if (rawDate is String) {
          dt = DateTime.tryParse(rawDate);
          if (dt == null) {
            final parts = rawDate.split(RegExp(r'[-/]'));
            if (parts.length == 3) {
              if (parts[0].length == 4) {
                dt = DateTime.tryParse('${parts[0]}-${parts[1].padLeft(2, '0')}-${parts[2].padLeft(2, '0')}');
              } else if (parts[2].length == 4) {
                dt = DateTime.tryParse('${parts[2]}-${parts[1].padLeft(2, '0')}-${parts[0].padLeft(2, '0')}');
              }
            }
          }
        }
        if (empId > 0 && dt != null) {
          final dateStr = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          await FirebaseAttendanceRepository().recalculateAttendanceForDate(empId, dateStr);
        }
      }
    } catch (_) {}
  }

  @override
  Future<List<PermissionBalance>> getAllEmployeeUsage(DateTime month) async {
    final allRequests = await getAllRequests();
    final targetMonthYear = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final policy = await getPermissionPolicy();

    final empActiveDaysMap = <int, Set<String>>{};
    for (final req in allRequests) {
      if (req.status == PermissionStatus.rejected || req.status == PermissionStatus.cancelled) {
        continue;
      }
      final reqMonthYear = '${req.date.year}-${req.date.month.toString().padLeft(2, '0')}';
      if (reqMonthYear == targetMonthYear) {
        empActiveDaysMap.putIfAbsent(req.employeeId, () => <String>{}).add(req.date.toIso8601String().split('T').first);
      }
    }

    final dailyLimitMins = (policy.dailyLimitHours * 60).round();
    final monthlyLimitMins = (policy.monthlyLimitHours * 60).round();

    return empActiveDaysMap.entries.map((e) {
      return PermissionBalance(
        employeeId: e.key,
        month: month,
        monthlyLimitMinutes: monthlyLimitMins,
        monthlyUsedMinutes: e.value.length * dailyLimitMins,
        todayLimitMinutes: dailyLimitMins,
        todayUsedMinutes: 0,
      );
    }).toList();
  }

  @override
  Future<void> clearAllRequests() async {
    try {
      final snap = await _requestsRef.get();
      for (final doc in snap.docs) {
        await doc.reference.delete();
      }
    } catch (_) {}
  }
}
