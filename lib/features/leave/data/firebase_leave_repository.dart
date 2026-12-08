import 'package:cloud_firestore/cloud_firestore.dart';

import '../domain/holiday.dart';
import '../domain/leave_request.dart';
import '../domain/leave_repository.dart';
import '../domain/leave_balance.dart';
import '../domain/leave_type.dart';
import '../domain/salary_calculation.dart';
import '../domain/permission_allowance.dart';
import '../domain/leave_overlap_validator.dart';
import '../../employee/domain/employee.dart';
import '../../attendance/domain/attendance_record.dart';
import '../../on_duty/domain/on_duty_assignment.dart';
import '../../attendance/domain/monthly_attendance_result.dart';
import '../../payroll/domain/payroll.dart';
import '../../permission/domain/permission_request.dart';

/// Full Firestore implementation of LeaveRepository.
/// Collections used:
///   leave_requests, leave_balances, leave_types,
///   loss_of_pay_records, leave_audit_logs
class FirebaseLeaveRepository implements LeaveRepository {
  final FirebaseFirestore _firestore;
  bool _seeded = false; // guard so seeding only runs once per instance

  FirebaseLeaveRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;


  // ── Collection references ──────────────────────────────────────────────────

  CollectionReference<Map<String, dynamic>> get _requestsRef =>
      _firestore.collection('leave_requests');

  CollectionReference<Map<String, dynamic>> get _balancesRef =>
      _firestore.collection('leave_balances');

  CollectionReference<Map<String, dynamic>> get _typesRef =>
      _firestore.collection('leave_types');

  CollectionReference<Map<String, dynamic>> get _lopRef =>
      _firestore.collection('loss_of_pay_records');

  CollectionReference<Map<String, dynamic>> get _auditRef =>
      _firestore.collection('leave_audit_logs');

  CollectionReference<Map<String, dynamic>> get _employeesRef =>
      _firestore.collection('employees');

  // ── Helpers ────────────────────────────────────────────────────────────────

  /// Converts a Firestore document + its ID into a [LeaveRequest].
  int _deriveId(Map<String, dynamic> data, String docId) {
    final rawId = data['id'];
    if (rawId is int && rawId != 0) return rawId;
    if (rawId is num && rawId.toInt() != 0) return rawId.toInt();

    final digitsOnly = docId.replaceAll(RegExp(r'\D'), '');
    if (digitsOnly.isNotEmpty) {
      final parsed = int.tryParse(digitsOnly);
      if (parsed != null && parsed != 0) return parsed;
    }
    return (docId.hashCode & 0x7FFFFFFF);
  }

  /// Converts a Firestore document + its ID into a [LeaveRequest].
  LeaveRequest _requestFromDoc(Map<String, dynamic> data, String docId) {
    final mutable = Map<String, dynamic>.from(data);
    mutable['id'] = _deriveId(data, docId);
    return LeaveRequest.fromMap(mutable);
  }

  LeaveBalance _balanceFromDoc(Map<String, dynamic> data, String docId) {
    final mutable = Map<String, dynamic>.from(data);
    mutable['id'] = _deriveId(data, docId);
    return LeaveBalance.fromMap(mutable);
  }

  LeaveType _typeFromDoc(Map<String, dynamic> data, String docId) {
    final mutable = Map<String, dynamic>.from(data);
    mutable['id'] = _deriveId(data, docId);
    return LeaveType.fromMap(mutable);
  }

  /// Converts dd-MM-yyyy string to DateTime (returns null on failure).
  DateTime? _parseDate(String s) {
    try {
      final p = s.split('-');
      if (p.length != 3) return null;
      return DateTime(int.parse(p[2]), int.parse(p[1]), int.parse(p[0]));
    } catch (_) {
      return null;
    }
  }

  /// Returns all dates (as dd-MM-yyyy strings) between [fromStr] and [toStr].
  List<String> _datesBetween(String fromStr, String toStr) {
    final from = _parseDate(fromStr);
    final to = _parseDate(toStr);
    if (from == null || to == null) return [fromStr];
    final list = <String>[];
    var curr = from;
    while (!curr.isAfter(to)) {
      final d = curr.day.toString().padLeft(2, '0');
      final m = curr.month.toString().padLeft(2, '0');
      list.add('$d-$m-${curr.year}');
      curr = curr.add(const Duration(days: 1));
    }
    return list;
  }

  // ── Seed helpers ───────────────────────────────────────────────────────────

  Future<void> _seedLeaveTypesIfEmpty() async {
    if (_seeded) return; // already ran this session
    _seeded = true;

    // Purge legacy non-leave-type documents if present
    final legacyNames = ['As Needed', 'Manual Allocation', 'No Leave', 'Monthly Leave'];
    for (final legacy in legacyNames) {
      final docId = legacy.replaceAll(' ', '_').toLowerCase();
      final docRef = _typesRef.doc(docId);
      final docSnap = await docRef.get();
      if (docSnap.exists) {
        await docRef.delete();
      }
      final querySnap = await _typesRef.where('name', isEqualTo: legacy).get();
      for (final doc in querySnap.docs) {
        await doc.reference.delete();
      }
    }

    final snap = await _typesRef.limit(1).get();
    if (snap.docs.isNotEmpty) return;

    final defaults = [
      const LeaveType(id: 1, name: 'Sick Leave', description: 'Medical leave allowance.', annualAllocation: 10.0, carryForward: 'Not allowed', colorHex: '#14B8A6', isActive: true),
      const LeaveType(id: 2, name: 'Casual Leave', description: 'Standard casual leave allowance.', annualAllocation: 12.0, carryForward: 'Up to 3 days', colorHex: '#6366F1', isActive: true),
      const LeaveType(id: 3, name: 'Annual Leave', description: 'Paid annual leave allowance.', annualAllocation: 15.0, carryForward: 'Up to 10 days', colorHex: '#22C55E', isActive: true),
      const LeaveType(id: 4, name: 'Optional Leave', description: 'Optional / Floating holiday leave.', annualAllocation: 3.0, carryForward: 'Not allowed', colorHex: '#F59E0B', isActive: true),
      const LeaveType(id: 5, name: 'Emergency Leave', description: 'Urgent emergency leave allowance.', annualAllocation: 5.0, carryForward: 'Not allowed', colorHex: '#F43F5E', isActive: true),
      const LeaveType(id: 6, name: 'Work From Home', description: 'Remote work allocation.', annualAllocation: 12.0, carryForward: 'Not allowed', colorHex: '#3B82F6', isActive: true),
      const LeaveType(id: 7, name: 'Comp Off', description: 'Compensatory off for extra work.', annualAllocation: 5.0, carryForward: 'Not allowed', colorHex: '#8B5CF6', isActive: true),
    ];

    final batch = _firestore.batch();
    for (final lt in defaults) {
      final docRef = _typesRef.doc(lt.name.replaceAll(' ', '_').toLowerCase());
      batch.set(docRef, {
        ...lt.toMap(),
        'created_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }
    await batch.commit();
  }

  // ── Leave Requests ─────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> _resolveEmployeeDoc({
    int employeeId = 0,
    String employeeUuid = '',
    String employeeCode = '',
  }) async {
    final uuid = employeeUuid.trim();
    final code = employeeCode.trim().toUpperCase();
    try {
      if (uuid.isNotEmpty) {
        final s = await _employeesRef.where('employee_uuid', isEqualTo: uuid).limit(1).get();
        if (s.docs.isNotEmpty) return s.docs.first.data();
      }
      if (code.isNotEmpty) {
        final s = await _employeesRef.where('employee_code', isEqualTo: code).limit(1).get();
        if (s.docs.isNotEmpty) return s.docs.first.data();
      }
      if (employeeId != 0) {
        final s = await _employeesRef.where('id', isEqualTo: employeeId).limit(1).get();
        if (s.docs.isNotEmpty) return s.docs.first.data();
      }
    } catch (_) {}
    return null;
  }

  Future<String> _resolveEmployeeUuid({
    int employeeId = 0,
    String employeeUuid = '',
    String employeeCode = '',
  }) async {
    final existing = employeeUuid.trim();
    if (existing.isNotEmpty) return existing;
    final data = await _resolveEmployeeDoc(
      employeeId: employeeId,
      employeeCode: employeeCode,
    );
    return (data?['employee_uuid'] ?? '').toString().trim();
  }

  String _extractDocCode(Map<String, dynamic> data) {
    final c1 = (data['employee_code'] ?? '').toString().trim().toUpperCase();
    if (c1.isNotEmpty) return c1;
    return (data['employee_custom_id'] ?? '').toString().trim().toUpperCase();
  }

  bool _matchesLeaveTarget(
    Map<String, dynamic> data, {
    String targetUuid = '',
    String targetCode = '',
  }) {
    final docUuid = (data['employee_uuid'] ?? '').toString().trim();
    if (targetUuid.isNotEmpty && docUuid.isNotEmpty) {
      return docUuid == targetUuid;
    }

    final docCode = _extractDocCode(data);
    if (targetCode.isNotEmpty && docCode.isNotEmpty) {
      if (docCode == targetCode) return true;
      final tPrefix = targetCode.replaceAll(RegExp(r'[^A-Z]'), '');
      final dPrefix = docCode.replaceAll(RegExp(r'[^A-Z]'), '');
      if (tPrefix.isNotEmpty && dPrefix.isNotEmpty && tPrefix != dPrefix) {
        return false;
      }
      final tDigits = targetCode.replaceAll(RegExp(r'\D'), '');
      final dDigits = docCode.replaceAll(RegExp(r'\D'), '');
      return tDigits.isNotEmpty && tDigits == dDigits;
    }
    return true;
  }

  @override
  Future<List<LeaveRequest>> getLeaveRequests(
    int employeeId, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    try {
      final targetUuid = (employeeUuid ?? '').trim();
      final targetCode = (employeeCode ?? '').trim().toUpperCase();
      final docsById = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};

      if (targetUuid.isNotEmpty) {
        final uuidSnap = await _requestsRef
            .where('employee_uuid', isEqualTo: targetUuid)
            .get();
        for (final d in uuidSnap.docs) {
          docsById[d.id] = d;
        }
      }

      if (employeeId != 0) {
        final snap = await _requestsRef
            .where('employee_id', isEqualTo: employeeId)
            .get();
        for (final d in snap.docs) {
          if (!_matchesLeaveTarget(
            d.data(),
            targetUuid: targetUuid,
            targetCode: targetCode,
          )) {
            continue;
          }
          docsById.putIfAbsent(d.id, () => d);
        }
      }

      final list = docsById.values.map((d) => _requestFromDoc(d.data(), d.id)).toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<LeaveRequest>> getAllLeaveRequests() async {
    try {
      final snap = await _requestsRef.get();
      final list = snap.docs.map((d) => _requestFromDoc(d.data(), d.id)).toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<LeaveRequest>> getLeaveRequestsForCalendar() async {
    final snap = await _requestsRef.get();
    return snap.docs.map((d) => _requestFromDoc(d.data(), d.id)).toList();
  }

  Future<DocumentSnapshot<Map<String, dynamic>>?> _findRequestDoc(int id) async {
    if (id != 0) {
      final snap = await _requestsRef.where('id', isEqualTo: id).limit(1).get();
      if (snap.docs.isNotEmpty) return snap.docs.first;
    }

    // Direct doc ID fallback
    final docDirect = await _requestsRef.doc(id.toString()).get();
    if (docDirect.exists) return docDirect;

    // Fallback searching all docs using exact same derivation formula
    final allSnap = await _requestsRef.get();
    for (final doc in allSnap.docs) {
      if (_deriveId(doc.data(), doc.id) == id) {
        return doc;
      }
    }
    return null;
  }

  @override
  Future<LeaveOverlapResult> checkLeaveOverlap({
    required int employeeId,
    String? employeeUuid,
    String? employeeCode,
    required String fromDate,
    required String toDate,
    required bool isHalfDay,
    String? halfDayPeriod,
    int? excludeRequestId,
  }) async {
    final existing = await getLeaveRequests(
      employeeId,
      employeeUuid: employeeUuid,
      employeeCode: employeeCode,
    );
    return LeaveOverlapValidator.checkOverlap(
      newFromDate: fromDate,
      newToDate: toDate,
      isHalfDay: isHalfDay,
      halfDayPeriod: halfDayPeriod,
      existingRequests: existing,
      excludeRequestId: excludeRequestId,
      employeeId: employeeId,
    );
  }

  @override
  Future<void> submitLeaveRequest(LeaveRequest request) async {
    if (request.id != 0) {
      throw StateError('Leave dates cannot be changed after submission.');
    }
    final resolvedUuid = await _resolveEmployeeUuid(
      employeeId: request.employeeId,
      employeeUuid: request.employeeUuid,
      employeeCode: request.employeeCustomId,
    );
    final enrichedRequest = resolvedUuid.isNotEmpty && request.employeeUuid.isEmpty
        ? request.copyWith(employeeUuid: resolvedUuid)
        : request;
    final overlap = await checkLeaveOverlap(
      employeeId: enrichedRequest.employeeId,
      employeeUuid: enrichedRequest.employeeUuid,
      employeeCode: enrichedRequest.employeeCustomId,
      fromDate: enrichedRequest.fromDate,
      toDate: enrichedRequest.toDate,
      isHalfDay: enrichedRequest.isHalfDay,
      halfDayPeriod: enrichedRequest.halfDayPeriod,
    );
    if (overlap.hasOverlap) {
      throw Exception(overlap.message);
    }
    if (enrichedRequest.leaveType.toLowerCase().startsWith('permission')) {
      await _validatePermissionRequest(enrichedRequest);
    }
    final docRef = _requestsRef.doc();
    final data = Map<String, dynamic>.from(enrichedRequest.toMap());
    if (resolvedUuid.isNotEmpty) {
      data['employee_uuid'] = resolvedUuid;
    }

    final generatedId = request.id != 0
        ? request.id
        : (DateTime.now().microsecondsSinceEpoch & 0x7FFFFFFF);
    data['id'] = generatedId;

    // Store lists as native Firestore arrays instead of JSON strings
    data['approved_dates'] = request.approvedDates;
    data['lop_dates'] = request.lopDates;
    data['created_at'] = request.createdAt.isNotEmpty
        ? request.createdAt
        : DateTime.now().toIso8601String();
    data['submitted_at'] = FieldValue.serverTimestamp();

    await docRef.set(data);

    try {
      final daysStr = request.numDays % 1 == 0
          ? request.numDays.toInt().toString()
          : request.numDays.toString();
      final notifDoc = _firestore.collection('notifications').doc();
      await notifDoc.set({
        'id': notifDoc.id,
        'title': 'New Leave Request',
        'message': '${request.employeeName} submitted a leave request for ${request.leaveType} ($daysStr days).',
        'type': 'leave_request',
        'required_permission': 'Leave Management',
        'sender_id': request.employeeId.toString(),
        if (resolvedUuid.isNotEmpty) 'sender_uuid': resolvedUuid,
        'sender_name': request.employeeName,
        'route': '/leave-management',
        'created_at': DateTime.now().toIso8601String(),
        'server_timestamp': FieldValue.serverTimestamp(),
        'read_by_employee_ids': <String>[],
        'metadata': {
          'leave_request_id': generatedId,
          'from_date': request.fromDate,
          'to_date': request.toDate,
        },
      });
    } catch (_) {}
  }

  @override
  Future<void> updateLeaveRequest(LeaveRequest request) async {
    final doc = await _findRequestDoc(request.id);
    if (doc == null || !doc.exists) {
      throw Exception('Leave request document not found for ID: ${request.id}');
    }
    final data = Map<String, dynamic>.from(request.toMap());
    data['approved_dates'] = request.approvedDates;
    data['lop_dates'] = request.lopDates;
    data['updated_at'] = FieldValue.serverTimestamp();
    await doc.reference.update(data);
  }

  Future<void> _validatePermissionRequest(LeaveRequest request) async {
    final requestedHours = request.numDays * 8;
    if (requestedHours <= 0 || requestedHours > 2.0001) {
      throw Exception('Only up to 2 hours of permission can be taken per day.');
    }
    final requestDate = _parsePermissionDate(request.fromDate);
    final requests = await getLeaveRequests(
      request.employeeId,
      employeeUuid: request.employeeUuid,
      employeeCode: request.employeeCustomId,
    );
    final active = requests.where((item) =>
        item.leaveType.toLowerCase().startsWith('permission') &&
        (item.status == 'Pending' || item.status == 'Approved'));

    // Check consecutive day restriction
    final reqDay = DateTime(requestDate.year, requestDate.month, requestDate.day);
    for (final item in active) {
      if (item.id == request.id) continue;
      final itemDate = _parsePermissionDate(item.fromDate);
      final activeDay = DateTime(itemDate.year, itemDate.month, itemDate.day);
      final diff = reqDay.difference(activeDay).inDays.abs();
      if (diff == 1) {
        throw Exception('Permissions cannot be applied on consecutive days. You already have a permission on ${item.fromDate}.');
      }
    }

    final usedToday = active
        .where((item) => item.fromDate == request.fromDate && item.id != request.id)
        .fold<double>(0, (acc, item) => acc + 2.0);
    final allowance = await getPermissionAllowance(request.employeeId, requestDate);
    if (usedToday >= allowance.dailyLimitHours || requestedHours > allowance.dailyLimitHours + 0.0001) {
      throw Exception('The ${allowance.dailyLimitHours.toStringAsFixed(0)}-hour permission limit for this day has already been used.');
    }
    // Each permission request consumes the full 2-hour daily allowance automatically
    if (allowance.usedHours + 2.0 > allowance.monthlyLimitHours + 0.0001) {
      throw Exception('Only ${allowance.monthlyLimitHours.toStringAsFixed(0)} hours of permission are available per month.');
    }
  }

  DateTime _parsePermissionDate(String value) {
    final parts = value.split('-');
    if (parts.length == 3) {
      return DateTime(int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0]));
    }
    return DateTime.now();
  }

  @override
  Future<PermissionAllowance> getPermissionAllowance(
    int employeeId,
    DateTime month, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    double monthlyLimit = 6.0;
    double dailyLimit = 2.0;
    try {
      final empData = await _resolveEmployeeDoc(
        employeeId: employeeId,
        employeeUuid: employeeUuid ?? '',
        employeeCode: employeeCode ?? '',
      );
      if (empData != null) {
        monthlyLimit = (empData['monthly_permission_limit_hours'] as num?)?.toDouble() ?? 6.0;
        dailyLimit = (empData['daily_permission_limit_hours'] as num?)?.toDouble() ?? 2.0;
      }
    } catch (_) {}

    final requests = await getLeaveRequests(
      employeeId,
      employeeUuid: employeeUuid,
      employeeCode: employeeCode,
    );
    final activePermissionDays = <String>{};
    for (final item in requests) {
      if (!item.leaveType.toLowerCase().startsWith('permission') ||
          (item.status != 'Pending' && item.status != 'Approved')) {
        continue;
      }
      final date = _parsePermissionDate(item.fromDate);
      if (date.year == month.year && date.month == month.month) {
        activePermissionDays.add(item.fromDate);
      }
    }

    // Each permission applied exhausts the full 2-hour daily quota
    final double used = activePermissionDays.length * 2.0;
    return PermissionAllowance(
      monthlyLimitHours: monthlyLimit,
      dailyLimitHours: dailyLimit,
      usedHours: used,
    );
  }

  // ── Approve / Deny ─────────────────────────────────────────────────────────

  Future<void> _revertPreviousApprovalEffects(LeaveRequest req) async {
    if (req.status != 'Approved') return;

    // 1. Delete previous LOP records for this request
    final lopSnap = await _lopRef.where('leave_request_id', isEqualTo: req.id).get();
    for (final doc in lopSnap.docs) {
      await doc.reference.delete();
    }

    // 2. Restore leave balance if paid leave days were previously approved
    if (req.approvedDates.isNotEmpty) {
      final requestLeaveType = req.leaveType.startsWith('Permission') ? 'Permission' : req.leaveType;
      final balance = await getLeaveBalance(
        req.employeeId,
        requestLeaveType,
        employeeUuid: req.employeeUuid,
        employeeCode: req.employeeCustomId,
      );
      final balanceDocRef = await _findBalanceDocRef(
        req.employeeId,
        requestLeaveType,
        employeeUuid: req.employeeUuid,
        employeeCode: req.employeeCustomId,
      );

      if (balanceDocRef != null) {
        final double restoredCount = req.approvedDates.length.toDouble();
        final double newUsed = (balance.usedLeaves - restoredCount).clamp(0.0, double.infinity);
        final double newAvailable = (balance.availableLeaves + restoredCount).clamp(0.0, balance.allowedLeaves);

        await balanceDocRef.update({
          'used_leaves': newUsed,
          'available_leaves': newAvailable,
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
    }
  }

  @override
  Future<void> approveLeaveRequest(
    int id,
    String adminName, {
    String approvalMode = 'as_calculated',
    String? overrideReason,
    LeaveRequest? fallbackRequest,
    List<String>? customApprovedDates,
    List<String>? customLopDates,
  }) async {
    // 1. Find the document
    final doc = await _findRequestDoc(id);
    LeaveRequest req;
    DocumentReference<Map<String, dynamic>> docRef;

    if (doc != null && doc.exists && doc.data() != null) {
      req = _requestFromDoc(doc.data()!, doc.id);
      docRef = doc.reference;
      await _revertPreviousApprovalEffects(req);
    } else if (fallbackRequest != null) {
      req = fallbackRequest;
      docRef = _requestsRef.doc(id != 0 ? id.toString() : null);
    } else {
      throw Exception('Leave request document not found for ID: $id');
    }

    // 2. Fetch employee details for leave policy and salary
    double grossSalary = 0.0;
    String employeePolicy = req.leavePolicySnapshot.isNotEmpty ? req.leavePolicySnapshot : 'Monthly Allocation';
    String resolvedUuid = req.employeeUuid.trim();
    final empData = await _resolveEmployeeDoc(
      employeeId: req.employeeId,
      employeeUuid: resolvedUuid,
      employeeCode: req.employeeCustomId,
    );
    if (empData != null) {
      grossSalary = (empData['salary_total_ctc'] as num?)?.toDouble() ?? 0.0;
      final rawPolicy = empData['leave_type'] as String?;
      if (rawPolicy != null && rawPolicy.isNotEmpty) {
        employeePolicy = rawPolicy;
      }
      if (resolvedUuid.isEmpty) {
        resolvedUuid = (empData['employee_uuid'] ?? '').toString().trim();
      }
    }
    if (resolvedUuid.isNotEmpty && req.employeeUuid.isEmpty) {
      req = req.copyWith(employeeUuid: resolvedUuid);
    }
    final double perDaySalary = grossSalary / 30.0;

    final allDates = _datesBetween(req.fromDate, req.toDate);
    final approvedDates = <String>[];
    final lopDates = <String>[];
    bool isOverride = (approvalMode == 'all_paid' && (employeePolicy == 'Manual Allocation' || employeePolicy == 'Monthly Allocation' || employeePolicy == 'No Leave'));

    final batch = _firestore.batch();

    if (customApprovedDates != null || customLopDates != null) {
      final selectedApproved = customApprovedDates ?? [];
      final selectedLop = customLopDates ?? [];
      approvedDates.addAll(selectedApproved);
      lopDates.addAll(selectedLop);

      for (final d in lopDates) {
        final lopRef = _lopRef.doc();
        batch.set(lopRef, {
          'employee_id': req.employeeId,
          if (resolvedUuid.isNotEmpty) 'employee_uuid': resolvedUuid,
          'leave_request_id': id,
          'date': d,
          'amount': perDaySalary,
          'created_at': DateTime.now().toIso8601String(),
        });
      }

      final requestLeaveType = req.leaveType.startsWith('Permission') ? 'Permission' : req.leaveType;
      final balance = await getLeaveBalance(
        req.employeeId,
        requestLeaveType,
        employeeUuid: resolvedUuid,
        employeeCode: req.employeeCustomId,
      );
      final balanceDocRef = await _findBalanceDocRef(
        req.employeeId,
        requestLeaveType,
        employeeUuid: resolvedUuid,
        employeeCode: req.employeeCustomId,
      );

      if (balanceDocRef != null && approvedDates.isNotEmpty) {
        batch.update(balanceDocRef, {
          'used_leaves': balance.usedLeaves + approvedDates.length,
          'available_leaves': (balance.availableLeaves - approvedDates.length).clamp(0.0, balance.allowedLeaves),
          'updated_at': FieldValue.serverTimestamp(),
        });
      }

      if (approvedDates.length > balance.availableLeaves) {
        isOverride = true;
      }
    } else if (employeePolicy == 'As Needed') {
      approvedDates.addAll(allDates);
    } else if (employeePolicy == 'No Leave') {
      if (approvalMode == 'all_paid') {
        approvedDates.addAll(allDates);
        isOverride = true;
      } else {
        lopDates.addAll(allDates);
        for (final d in lopDates) {
          final lopRef = _lopRef.doc();
          batch.set(lopRef, {
            'employee_id': req.employeeId,
            if (resolvedUuid.isNotEmpty) 'employee_uuid': resolvedUuid,
            'leave_request_id': id,
            'date': d,
            'amount': perDaySalary,
            'created_at': DateTime.now().toIso8601String(),
          });
        }
      }
    } else {
      // Manual Allocation / Monthly Allocation
      final requestLeaveType = req.leaveType.startsWith('Permission') ? 'Permission' : req.leaveType;
      final balance = await getLeaveBalance(
        req.employeeId,
        requestLeaveType,
        employeeUuid: resolvedUuid,
        employeeCode: req.employeeCustomId,
      );
      final balanceDocRef = await _findBalanceDocRef(
        req.employeeId,
        requestLeaveType,
        employeeUuid: resolvedUuid,
        employeeCode: req.employeeCustomId,
      );

      if (approvalMode == 'all_paid') {
        approvedDates.addAll(allDates);
        isOverride = true;
        if (balanceDocRef != null) {
          batch.update(balanceDocRef, {
            'used_leaves': balance.usedLeaves + allDates.length,
            'available_leaves': (balance.availableLeaves - allDates.length).clamp(0.0, balance.allowedLeaves),
            'updated_at': FieldValue.serverTimestamp(),
          });
        }
      } else if (approvalMode == 'all_lop') {
        lopDates.addAll(allDates);
        for (final d in lopDates) {
          final lopRef = _lopRef.doc();
          batch.set(lopRef, {
            'employee_id': req.employeeId,
            if (resolvedUuid.isNotEmpty) 'employee_uuid': resolvedUuid,
            'leave_request_id': id,
            'date': d,
            'amount': perDaySalary,
            'created_at': DateTime.now().toIso8601String(),
          });
        }
      } else {
        double currentAvailable = balance.availableLeaves;
        double currentUsed = balance.usedLeaves;

        for (final d in allDates) {
          if (currentAvailable >= 1.0) {
            currentAvailable -= 1.0;
            currentUsed += 1.0;
            approvedDates.add(d);
          } else {
            lopDates.add(d);
            final lopRef = _lopRef.doc();
            batch.set(lopRef, {
              'employee_id': req.employeeId,
              if (resolvedUuid.isNotEmpty) 'employee_uuid': resolvedUuid,
              'leave_request_id': id,
              'date': d,
              'amount': perDaySalary,
              'created_at': DateTime.now().toIso8601String(),
            });
          }
        }

        if (balanceDocRef != null) {
          batch.update(balanceDocRef, {
            'used_leaves': currentUsed,
            'available_leaves': currentAvailable,
            'updated_at': FieldValue.serverTimestamp(),
          });
        }
      }
    }

    // Update leave request
    batch.set(docRef, {
      ...req.toMap(),
      'id': req.id != 0 ? req.id : id,
      'status': 'Approved',
      'approved_dates': approvedDates,
      'lop_dates': lopDates,
      'calculated_paid_days': approvedDates.length.toDouble(),
      'calculated_lop_days': lopDates.length.toDouble(),
      'paid_days': approvedDates.length.toDouble(),
      'lop_days': lopDates.length.toDouble(),
      'is_override': isOverride,
      'override_reason': overrideReason,
      'approved_by': adminName,
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    final detailText = approvalMode == 'custom_split'
        ? 'Custom Approval: ${approvedDates.length} Paid, ${lopDates.length} LOP (${approvedDates.join(", ")} | LOP: ${lopDates.join(", ")})'
        : isOverride
            ? 'Approved all ${allDates.length} day(s) as Paid Leave via Super Admin Override. Reason: ${overrideReason ?? "N/A"}'
            : 'Approved ${allDates.length} day(s): ${approvedDates.length} Paid, ${lopDates.length} LOP';

    final auditRef = _auditRef.doc();
    batch.set(auditRef, {
      'leave_request_id': id,
      'action': 'Approved',
      'performed_by': adminName,
      'timestamp': DateTime.now().toIso8601String(),
      'details': detailText,
    });

    await batch.commit();
  }

  @override
  Future<void> denyLeaveRequest(int id, String adminName, {String? reason, LeaveRequest? fallbackRequest}) async {
    final doc = await _findRequestDoc(id);
    LeaveRequest req;
    DocumentReference<Map<String, dynamic>> docRef;

    if (doc != null && doc.exists && doc.data() != null) {
      req = _requestFromDoc(doc.data()!, doc.id);
      docRef = doc.reference;
      await _revertPreviousApprovalEffects(req);
    } else if (fallbackRequest != null) {
      req = fallbackRequest;
      docRef = _requestsRef.doc(id != 0 ? id.toString() : null);
    } else {
      throw Exception('Leave request document not found for ID: $id');
    }

    final batch = _firestore.batch();

    batch.set(docRef, {
      ...req.toMap(),
      'id': req.id != 0 ? req.id : id,
      'status': 'Denied',
      'approved_dates': [],
      'lop_dates': [],
      if (reason != null && reason.isNotEmpty) 'rejection_reason': reason,
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    final auditRef = _auditRef.doc();
    batch.set(auditRef, {
      'leave_request_id': id,
      'action': 'Denied',
      'performed_by': adminName,
      'timestamp': DateTime.now().toIso8601String(),
      'details': reason != null && reason.isNotEmpty ? 'Denied: $reason' : 'Leave request denied.',
    });

    await batch.commit();
  }

  @override
  Future<void> cancelLeaveRequest(int id, String employeeName) async {
    final doc = await _findRequestDoc(id);
    if (doc == null || !doc.exists || doc.data() == null) {
      throw Exception('Leave request document not found for ID: $id');
    }
    final docRef = doc.reference;

    final batch = _firestore.batch();

    batch.update(docRef, {
      'id': id,
      'status': 'Cancelled',
      'updated_at': FieldValue.serverTimestamp(),
    });

    final auditRef = _auditRef.doc();
    batch.set(auditRef, {
      'leave_request_id': id,
      'action': 'Cancelled',
      'performed_by': employeeName,
      'timestamp': DateTime.now().toIso8601String(),
      'details': 'Leave request cancelled by employee.',
    });

    await batch.commit();
  }

  // ── Leave Balances ─────────────────────────────────────────────────────────

  @override
  Future<List<LeaveBalance>> getLeaveBalances(
    int employeeId, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    final targetUuid = (employeeUuid ?? '').trim();
    final targetCode = (employeeCode ?? '').trim().toUpperCase();
    final docsById = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
    if (targetUuid.isNotEmpty) {
      final uuidSnap = await _balancesRef
          .where('employee_uuid', isEqualTo: targetUuid)
          .get();
      for (final d in uuidSnap.docs) {
        docsById[d.id] = d;
      }
    }
    if (employeeId != 0) {
      final snap = await _balancesRef
          .where('employee_id', isEqualTo: employeeId)
          .get();
      for (final d in snap.docs) {
        if (!_matchesLeaveTarget(
          d.data(),
          targetUuid: targetUuid,
          targetCode: targetCode,
        )) {
          continue;
        }
        docsById.putIfAbsent(d.id, () => d);
      }
    }
    return docsById.values.map((d) => _balanceFromDoc(d.data(), d.id)).toList();
  }

  @override
  Future<LeaveBalance> getLeaveBalance(
    int employeeId,
    String leaveType, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    final targetUuid = await _resolveEmployeeUuid(
      employeeId: employeeId,
      employeeUuid: employeeUuid ?? '',
      employeeCode: employeeCode ?? '',
    );
    final targetCode = (employeeCode ?? '').trim().toUpperCase();

    if (targetUuid.isNotEmpty) {
      final uuidSnap = await _balancesRef
          .where('employee_uuid', isEqualTo: targetUuid)
          .where('leave_type', isEqualTo: leaveType)
          .limit(1)
          .get();
      if (uuidSnap.docs.isNotEmpty) {
        return _balanceFromDoc(uuidSnap.docs.first.data(), uuidSnap.docs.first.id);
      }
    }

    final snap = await _balancesRef
        .where('employee_id', isEqualTo: employeeId)
        .where('leave_type', isEqualTo: leaveType)
        .get();

    for (final d in snap.docs) {
      if (_matchesLeaveTarget(
        d.data(),
        targetUuid: targetUuid,
        targetCode: targetCode,
      )) {
        return _balanceFromDoc(d.data(), d.id);
      }
    }

    // 1. Check for employee override first (filtered by UUID / code)
    final overrideSnap = await _overridesRef
        .where('employee_id', isEqualTo: employeeId)
        .where('leave_type', isEqualTo: leaveType)
        .get();
    QueryDocumentSnapshot<Map<String, dynamic>>? matchedOverride;
    for (final d in overrideSnap.docs) {
      if (_matchesLeaveTarget(
        d.data(),
        targetUuid: targetUuid,
        targetCode: targetCode,
      )) {
        matchedOverride = d;
        break;
      }
    }

    double allowed = 12.0;
    String freq = 'Monthly';
    String effDate = '';

    if (matchedOverride != null) {
      allowed = (matchedOverride.data()['override_days'] as num?)?.toDouble() ?? 12.0;
    } else {
      // 2. Check leave_types policy allocation
      final typeDocId = leaveType.replaceAll(' ', '_').toLowerCase();
      final typeSnap = await _typesRef.doc(typeDocId).get();
      if (typeSnap.exists) {
        allowed = (typeSnap.data()?['annual_allocation'] as num?)?.toDouble() ?? 12.0;
      } else {
        final empData = await _resolveEmployeeDoc(
          employeeId: employeeId,
          employeeUuid: targetUuid,
          employeeCode: employeeCode ?? '',
        );
        if (empData != null) {
          allowed = (empData['allowed_leaves'] as num?)?.toDouble() ?? 12.0;
          freq = empData['leave_allocation_frequency'] as String? ?? 'Monthly';
          effDate = empData['effective_date'] as String? ?? '';
        }
      }
    }

    final newBalance = LeaveBalance(
      id: 0,
      employeeId: employeeId,
      employeeUuid: targetUuid,
      leaveType: leaveType,
      allowedLeaves: allowed,
      usedLeaves: 0.0,
      availableLeaves: allowed,
      effectiveDate: effDate,
      allocationFrequency: freq,
    );

    // Persist the new balance
    final balanceKey = targetUuid.isNotEmpty ? targetUuid : employeeId.toString();
    final docRef = _balancesRef
        .doc('${balanceKey}_${leaveType.replaceAll(' ', '_').toLowerCase()}');
    await docRef.set({
      ...newBalance.toMap(),
      'created_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    final createdSnap = await docRef.get();
    return _balanceFromDoc(createdSnap.data()!, createdSnap.id);
  }

  /// Helper: find the DocumentReference for a balance by employee+leaveType.
  Future<DocumentReference<Map<String, dynamic>>?> _findBalanceDocRef(
    int employeeId,
    String leaveType, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    final targetUuid = (employeeUuid ?? '').trim();
    final targetCode = (employeeCode ?? '').trim().toUpperCase();
    final typeKey = leaveType.replaceAll(' ', '_').toLowerCase();
    if (targetUuid.isNotEmpty) {
      final uuidDirect = await _balancesRef.doc('${targetUuid}_$typeKey').get();
      if (uuidDirect.exists) return uuidDirect.reference;
      final uuidSnap = await _balancesRef
          .where('employee_uuid', isEqualTo: targetUuid)
          .where('leave_type', isEqualTo: leaveType)
          .limit(1)
          .get();
      if (uuidSnap.docs.isNotEmpty) return uuidSnap.docs.first.reference;
    }

    // Try deterministic legacy doc ID (only if UUID and code do not conflict)
    final docId = '${employeeId}_$typeKey';
    final directDoc = await _balancesRef.doc(docId).get();
    if (directDoc.exists) {
      if (_matchesLeaveTarget(
        directDoc.data() ?? const {},
        targetUuid: targetUuid,
        targetCode: targetCode,
      )) {
        return directDoc.reference;
      }
    }

    // Fall back to query
    final snap = await _balancesRef
        .where('employee_id', isEqualTo: employeeId)
        .where('leave_type', isEqualTo: leaveType)
        .get();
    for (final d in snap.docs) {
      if (_matchesLeaveTarget(
        d.data(),
        targetUuid: targetUuid,
        targetCode: targetCode,
      )) {
        return d.reference;
      }
    }
    return null;
  }

  // ── Leave Types ────────────────────────────────────────────────────────────

  @override
  Future<List<LeaveType>> getLeaveTypes() async {
    try {
      await _seedLeaveTypesIfEmpty();
      final snap = await _typesRef.get();
      return snap.docs.map((d) => _typeFromDoc(d.data(), d.id)).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> addLeaveType(LeaveType leaveType) async {
    final docId = leaveType.name.replaceAll(' ', '_').toLowerCase();
    await _typesRef.doc(docId).set({
      ...leaveType.toMap(),
      'created_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  @override
  Future<void> updateLeaveType(LeaveType leaveType) async {
    final docId = leaveType.name.replaceAll(' ', '_').toLowerCase();
    await _typesRef.doc(docId).set(leaveType.toMap(), SetOptions(merge: true));
  }

  @override
  Future<void> deleteLeaveType(int id) async {
    final snap = await _typesRef.where('id', isEqualTo: id).get();
    for (final doc in snap.docs) {
      await doc.reference.delete();
    }
  }

  CollectionReference<Map<String, dynamic>> get _overridesRef =>
      _firestore.collection('leave_employee_overrides');

  @override
  Future<List<Map<String, dynamic>>> getEmployeeOverrides() async {
    final snap = await _overridesRef.get();
    return snap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
  }

  @override
  Future<void> addEmployeeOverride(Map<String, dynamic> override) async {
    await _overridesRef.add({
      ...override,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> deleteEmployeeOverride(int id) async {
    final snap = await _overridesRef.where('id', isEqualTo: id).get();
    for (final doc in snap.docs) {
      await doc.reference.delete();
    }
  }

  // ── Salary / LOP Calculation ───────────────────────────────────────────────

  @override
  Future<SalaryCalculation> calculateSalaryAndLop(
    int employeeId,
    int year,
    int month, {
    String? employeeUuid,
    String? employeeCode,
    int workingDays = 30,
    DateTime? startDate,
    DateTime? endDateExclusive,
    PayrollSettings? settings,
  }) async {
    // 1. Fetch employee salary & profile
    double grossSalary = 0.0;
    Employee? employee;
    final empData = await _resolveEmployeeDoc(
      employeeId: employeeId,
      employeeUuid: employeeUuid ?? '',
      employeeCode: employeeCode ?? '',
    );
    if (empData != null) {
      grossSalary = (empData['salary_total_ctc'] as num?)?.toDouble() ?? 0.0;
      employee = Employee.fromMap(empData);
    }
    final resolvedUuid = (employeeUuid ?? '').trim().isNotEmpty
        ? employeeUuid!.trim()
        : (employee?.employeeUuid.trim() ?? '');
    final resolvedCode = (employeeCode ?? '').trim().isNotEmpty
        ? employeeCode!.trim().toUpperCase()
        : (employee?.employeeId.trim().toUpperCase() ?? '');

    final double perDaySalary =
        workingDays > 0 ? (grossSalary / workingDays) : 0.0;

    // 2. Resolve payroll period date bounds
    final pSettings = settings ?? const PayrollSettings();
    final defaultPeriod = pSettings.getPayrollPeriod(year, month);
    final effStart = startDate ?? defaultPeriod.startDate;
    final effEndExclusive = endDateExclusive ?? defaultPeriod.endDateExclusive;

    // Helper: checks if a date string falls within [effStart, effEndExclusive) or matches month/year
    bool isDateInPeriod(String dateStr) {
      try {
        DateTime? parsed;
        if (dateStr.contains('-')) {
          final parts = dateStr.split('-');
          if (parts[0].length == 4) {
            parsed = DateTime.tryParse(dateStr);
          } else if (parts.length >= 3) {
            final day = int.tryParse(parts[0]);
            final m = int.tryParse(parts[1]);
            final y = int.tryParse(parts[2]);
            if (day != null && m != null && y != null) {
              parsed = DateTime(y, m, day);
            }
          }
        } else if (dateStr.contains('/')) {
          final parts = dateStr.split('/');
          if (parts.length >= 3) {
            final day = int.tryParse(parts[0]);
            final m = int.tryParse(parts[1]);
            final y = int.tryParse(parts[2]);
            if (day != null && m != null && y != null) {
              parsed = DateTime(y, m, day);
            }
          }
        }
        if (parsed != null) {
          return (parsed.isAfter(effStart) || parsed.isAtSameMomentAs(effStart)) &&
              parsed.isBefore(effEndExclusive);
        }
      } catch (_) {}
      final monthStr = month.toString().padLeft(2, '0');
      return dateStr.contains('-$monthStr-$year') || dateStr.contains('$year-$monthStr');
    }

    // 3. Fetch attendance components for MonthlyAttendanceCalculator
    List<LeaveRequest> leaves = [];
    try {
      leaves = await getLeaveRequests(
        employeeId,
        employeeUuid: resolvedUuid,
        employeeCode: resolvedCode,
      );
    } catch (_) {}

    bool matchesEmpDoc(Map<String, dynamic> d) => _matchesLeaveTarget(
          d,
          targetUuid: resolvedUuid,
          targetCode: resolvedCode,
        );

    List<OnDutyAssignment> odAssignments = [];
    try {
      final byId = await _firestore
          .collection('on_duty_assignments')
          .where('employee_id', isEqualTo: employeeId)
          .get();
      final docsMap = <String, Map<String, dynamic>>{};
      if (resolvedUuid.isNotEmpty) {
        final byUuid = await _firestore
            .collection('on_duty_assignments')
            .where('employee_uuid', isEqualTo: resolvedUuid)
            .get();
        for (final d in byUuid.docs) {
          docsMap[d.id] = d.data();
        }
      }
      for (final d in byId.docs) {
        if (matchesEmpDoc(d.data())) {
          docsMap.putIfAbsent(d.id, () => d.data());
        }
      }
      odAssignments = docsMap.values.map(OnDutyAssignment.fromMap).toList();
    } catch (_) {}

    List<AttendanceRecord> attRecords = [];
    try {
      final docsMap = <String, Map<String, dynamic>>{};
      if (resolvedUuid.isNotEmpty) {
        final byUuid = await _firestore
            .collection('attendance_records')
            .where('employee_uuid', isEqualTo: resolvedUuid)
            .get();
        for (final d in byUuid.docs) {
          docsMap[d.id] = d.data();
        }
      }
      final byId = await _firestore
          .collection('attendance_records')
          .where('employee_id', isEqualTo: employeeId)
          .get();
      for (final d in byId.docs) {
        if (matchesEmpDoc(d.data())) {
          docsMap.putIfAbsent(d.id, () => d.data());
        }
      }
      attRecords = docsMap.values.map(AttendanceRecord.fromMap).toList();
    } catch (_) {}

    List<PermissionRequest> permissions = [];
    try {
      final docsMap = <String, Map<String, dynamic>>{};
      if (resolvedUuid.isNotEmpty) {
        final byUuid = await _firestore
            .collection('permission_requests')
            .where('employee_uuid', isEqualTo: resolvedUuid)
            .get();
        for (final d in byUuid.docs) {
          docsMap[d.id] = d.data();
        }
      }
      final byId = await _firestore
          .collection('permission_requests')
          .where('employee_id', isEqualTo: employeeId)
          .get();
      for (final d in byId.docs) {
        if (matchesEmpDoc(d.data())) {
          docsMap.putIfAbsent(d.id, () => d.data());
        }
      }
      permissions = docsMap.values.map(PermissionRequest.fromMap).toList();
    } catch (_) {}

    List<String> holidays = [];
    try {
      holidays = await getHolidays();
    } catch (_) {}

    // 4. Single Source of Truth: MonthlyAttendanceCalculator over exact payroll period
    MonthlyAttendanceResult? attendanceResult;
    if (employee != null) {
      attendanceResult = MonthlyAttendanceCalculator.calculate(
        employee: employee,
        year: year,
        month: month,
        records: attRecords,
        leaves: leaves,
        onDutyAssignments: odAssignments,
        holidays: holidays,
        permissions: permissions,
        startDate: effStart,
        endDateExclusive: effEndExclusive,
        referenceDate: effEndExclusive.subtract(const Duration(seconds: 1)),
      );
    }

    // 5. Evaluate DOJ Pro-Rata & LOP Breakdown
    final int beforeJoiningDays = attendanceResult?.beforeJoiningCount ?? 0;
    final int totalDaysInCycle = attendanceResult?.totalDaysInMonth ?? 30;
    final int eligibleDays = (totalDaysInCycle - beforeJoiningDays).clamp(0, totalDaysInCycle);

    final double baseEligibleGross = beforeJoiningDays > 0
        ? (workingDays > 0 ? (perDaySalary * eligibleDays).clamp(0.0, grossSalary) : grossSalary)
        : grossSalary;

    final double approvedDaysCount = attendanceResult?.onLeaveCount.toDouble() ?? 0.0;
    final double scheduledWorkingDays = pSettings.workingDaysInMonth > 0
        ? pSettings.workingDaysInMonth
        : (attendanceResult?.totalWorkingDays != null && attendanceResult!.totalWorkingDays > 0
            ? attendanceResult.totalWorkingDays.toDouble()
            : workingDays.toDouble());
    final double dailyRequiredHours = pSettings.standardDailyWorkingHours > 0
        ? pSettings.standardDailyWorkingHours
        : (employee != null && employee.requiredWorkingHours > 0 ? employee.requiredWorkingHours : 9.0);

    final double totalScheduledHours = scheduledWorkingDays * dailyRequiredHours;
    final double hourlyRate = totalScheduledHours > 0 ? (grossSalary / totalScheduledHours) : 0.0;

    final double rawShortfall = attendanceResult?.totalShortfallHours ?? 0.0;
    final double paidLeaveHours = approvedDaysCount * dailyRequiredHours;
    final double lopHours = (rawShortfall - paidLeaveHours).clamp(0.0, 9999.0);
    final double lopDeduction = double.parse((lopHours * hourlyRate).toStringAsFixed(2));
    final double payableSalary = (baseEligibleGross - lopDeduction).clamp(0.0, grossSalary);
    final double totalLopDays = lopHours / (dailyRequiredHours > 0 ? dailyRequiredHours : 9.0);

    return SalaryCalculation(
      grossMonthlySalary: grossSalary,
      totalWorkingDays: workingDays,
      perDaySalary: perDaySalary,
      totalApprovedLeaveDays: approvedDaysCount,
      totalLopDays: totalLopDays,
      lopDeductionAmount: lopDeduction,
      finalPayableSalary: payableSalary,
    );
  }

  // ── Audit Logs ─────────────────────────────────────────────────────────────

  @override
  Future<List<Map<String, dynamic>>> getAuditLogs(int leaveRequestId) async {
    final snap = await _auditRef
        .where('leave_request_id', isEqualTo: leaveRequestId)
        .get();
    final list = snap.docs.map((d) => d.data()).toList();
    // Sort client-side — avoids requiring a Firestore composite index
    list.sort((a, b) {
      final ta = a['timestamp'] as String? ?? '';
      final tb = b['timestamp'] as String? ?? '';
      return tb.compareTo(ta);
    });
    return list;
  }

  @override
  Future<List<String>> getHolidays() async {
    try {
      final hSnap = await _firestore.collection('holidays').get();
      final List<String> list = [];
      for (final doc in hSnap.docs) {
        final data = doc.data();
        final isActive = data['is_active'] as bool? ?? true;
        if (!isActive) continue;
        final d = data['date']?.toString();
        if (d != null && d.isNotEmpty) list.add(d);
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<Holiday>> getHolidayList() async {
    try {
      final snap = await _firestore.collection('holidays').get();
      final list = snap.docs.map((d) => Holiday.fromMap(d.data(), d.id)).toList();
      list.sort((a, b) {
        return a.date.compareTo(b.date);
      });
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> addHoliday(Holiday holiday) async {
    final docRef = _firestore.collection('holidays').doc();
    final newHoliday = holiday.copyWith(id: docRef.id);
    await docRef.set(newHoliday.toMap());
  }

  @override
  Future<void> addHolidays(List<Holiday> holidays) async {
    if (holidays.isEmpty) return;
    final batch = _firestore.batch();
    for (final holiday in holidays) {
      final docRef = _firestore.collection('holidays').doc();
      final newHoliday = holiday.copyWith(id: docRef.id);
      batch.set(docRef, newHoliday.toMap());
    }
    await batch.commit();
  }

  @override
  Future<void> updateHoliday(Holiday holiday) async {
    if (holiday.id.isEmpty) return;
    await _firestore.collection('holidays').doc(holiday.id).set(holiday.toMap(), SetOptions(merge: true));
  }

  @override
  Future<void> deleteHoliday(String id) async {
    if (id.isEmpty) return;
    await _firestore.collection('holidays').doc(id).delete();
  }
}
