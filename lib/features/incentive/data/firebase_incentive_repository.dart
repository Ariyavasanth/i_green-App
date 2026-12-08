import 'package:cloud_firestore/cloud_firestore.dart';

import '../domain/incentive_payout_ledger.dart';
import '../domain/incentive_repository.dart';
import '../domain/incentive_request.dart';
import '../domain/incentive_settings.dart';

class FirebaseIncentiveRepository implements IncentiveRepository {
  FirebaseIncentiveRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _requests =>
      _firestore.collection('incentive_requests');

  CollectionReference<Map<String, dynamic>> get _payoutLedgers =>
      _firestore.collection('incentive_payout_ledgers');

  DocumentReference<Map<String, dynamic>> get _settings =>
      _firestore.collection('incentive_settings').doc('global');

  int _id(Map<String, dynamic> data, String documentId) {
    final value = data['id'];
    if (value is num && value.toInt() > 0) return value.toInt();
    return documentId.hashCode & 0x7FFFFFFF;
  }

  IncentiveRequest _request(Map<String, dynamic> source, String documentId) {
    final data = Map<String, dynamic>.from(source);
    data['id'] = _id(data, documentId);
    if (data['created_at'] is Timestamp) {
      data['created_at'] =
          (data['created_at'] as Timestamp).toDate().toIso8601String();
    }
    return IncentiveRequest.fromMap(data);
  }

  IncentivePayoutLedger _ledger(Map<String, dynamic> source, String documentId) {
    final data = Map<String, dynamic>.from(source);
    if (data['created_at'] is Timestamp) {
      data['created_at'] =
          (data['created_at'] as Timestamp).toDate().toIso8601String();
    }
    if (data['released_at'] is Timestamp) {
      data['released_at'] =
          (data['released_at'] as Timestamp).toDate().toIso8601String();
    }
    return IncentivePayoutLedger.fromMap(data, documentId);
  }

  Future<DocumentSnapshot<Map<String, dynamic>>?> _find(int id) async {
    final query = await _requests.where('id', isEqualTo: id).limit(1).get();
    if (query.docs.isNotEmpty) return query.docs.first;
    final direct = await _requests.doc(id.toString()).get();
    return direct.exists ? direct : null;
  }

  @override
  Future<List<IncentiveRequest>> getAllRequests() async {
    final snapshot = await _requests.get();
    final result = snapshot.docs
        .map((document) => _request(document.data(), document.id))
        .toList();
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  @override
  Stream<List<IncentiveRequest>> watchAllRequests() {
    return _requests.snapshots().map((snapshot) {
      final result = snapshot.docs
          .map((document) => _request(document.data(), document.id))
          .toList();
      result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return result;
    });
  }

  @override
  Future<List<IncentiveRequest>> getRequestsByEmployeeName(String employeeName) async {
    final snapshot = await _requests
        .where('employee_name', isEqualTo: employeeName)
        .get();
    final result = snapshot.docs
        .map((document) => _request(document.data(), document.id))
        .toList();
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  @override
  Future<IncentiveRequest?> getRequestById(int id) async {
    final document = await _find(id);
    final data = document?.data();
    return data == null ? null : _request(data, document!.id);
  }

  Future<({String uuid, String code})> _resolveEmployeeIdentity({
    int? employeeId,
    String employeeUuid = '',
    String employeeCode = '',
  }) async {
    var uuid = employeeUuid.trim();
    var code = employeeCode.trim().toUpperCase();
    if (uuid.isNotEmpty) return (uuid: uuid, code: code);
    try {
      QuerySnapshot<Map<String, dynamic>>? snap;
      if (code.isNotEmpty) {
        snap = await _firestore
            .collection('employees')
            .where('employee_code', isEqualTo: code)
            .limit(1)
            .get();
      } else if (employeeId != null && employeeId != 0) {
        snap = await _firestore
            .collection('employees')
            .where('id', isEqualTo: employeeId)
            .limit(1)
            .get();
      }
      if (snap != null && snap.docs.isNotEmpty) {
        final d = snap.docs.first.data();
        uuid = (d['employee_uuid'] ?? '').toString().trim();
        if (code.isEmpty) {
          code = (d['employee_code'] ?? d['employee_id'] ?? '').toString().trim().toUpperCase();
        }
      }
    } catch (_) {}
    return (uuid: uuid, code: code);
  }

  @override
  Future<void> createRequest(IncentiveRequest request) async {
    final identity = await _resolveEmployeeIdentity(
      employeeId: request.employeeId,
      employeeUuid: request.employeeUuid,
      employeeCode: request.employeeCode,
    );
    final enriched = request.copyWith(
      employeeUuid: identity.uuid.isNotEmpty ? identity.uuid : request.employeeUuid,
      employeeCode: identity.code.isNotEmpty ? identity.code : request.employeeCode,
    );
    final data = Map<String, dynamic>.from(enriched.toMap());
    final genId = enriched.id ?? (DateTime.now().microsecondsSinceEpoch & 0x7FFFFFFF);
    data['id'] = genId;
    data['updated_at'] = FieldValue.serverTimestamp();
    await _requests.doc().set(data);

    try {
      final notifDoc = _firestore.collection('notifications').doc();
      final amtStr = enriched.amount.toStringAsFixed(0);
      await notifDoc.set({
        'id': notifDoc.id,
        'title': 'New Incentive Request',
        'message': '${enriched.employeeName} submitted an incentive request for ${enriched.productName} (₹$amtStr).',
        'type': 'incentive_request',
        'required_permission': 'Incentive Management',
        'sender_id': enriched.employeeId?.toString(),
        if (enriched.employeeUuid.isNotEmpty) 'sender_uuid': enriched.employeeUuid,
        'sender_name': enriched.employeeName,
        'route': '/incentive-management',
        'created_at': DateTime.now().toIso8601String(),
        'server_timestamp': FieldValue.serverTimestamp(),
        'read_by_employee_ids': <String>[],
        'metadata': {
          'incentive_request_id': genId,
          'product_name': request.productName,
          'site': request.site,
          'amount': request.amount,
        },
      });
    } catch (_) {}
  }

  @override
  Future<void> cancelRequest(int id) async {
    final document = await _find(id);
    if (document == null || document.data()?['status'] != 'Pending') return;
    await document.reference.update({
      'status': 'Cancelled',
      'updated_at': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> updateRequest(IncentiveRequest request) async {
    if (request.id == null) return;
    final document = await _find(request.id!);
    if (document == null || document.data()?['status'] != 'Pending') return;
    final data = Map<String, dynamic>.from(request.toMap());
    data['updated_at'] = FieldValue.serverTimestamp();
    await document.reference.set(data, SetOptions(merge: true));
  }

  @override
  Future<void> updateRequestStatus(
    int id,
    String status, {
    double? verifiedMeters,
    double? approvedAmount,
  }) async {
    final document = await _find(id);
    if (document == null) return;
    final data = <String, dynamic>{
      'status': status,
      'updated_at': FieldValue.serverTimestamp(),
    };
    if (verifiedMeters != null) data['verified_meters'] = verifiedMeters;
    if (approvedAmount != null) data['approved_amount'] = approvedAmount;
    await document.reference.update(data);
  }

  @override
  Future<IncentiveSettings> getIncentiveSettings() async {
    final document = await _settings.get();
    final data = document.data();
    return data == null
        ? const IncentiveSettings()
        : IncentiveSettings.fromMap(data);
  }

  @override
  Future<void> updateIncentiveSettings(IncentiveSettings settings) async {
    await _settings.set({
      ...settings.toMap(),
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  @override
  Future<List<IncentiveRequest>> getApprovedRequestsForEmployee({
    int? employeeId,
    String? employeeUuid,
    String? employeeName,
    String? employeeCode,
    DateTime? startDate,
    DateTime? endDateExclusive,
  }) async {
    final all = await getAllRequests();
    final targetUuid = (employeeUuid ?? '').trim();
    final normEmpName = employeeName?.trim().toLowerCase() ?? '';
    final normEmpCode = employeeCode?.trim().toLowerCase().replaceAll('-', '').replaceAll(' ', '') ?? '';
    final targetPrefix = (employeeCode ?? '').trim().toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');

    return all.where((req) {
      if (req.status.trim().toLowerCase() != 'approved') return false;

      if (targetUuid.isNotEmpty && req.employeeUuid.isNotEmpty) {
        return req.employeeUuid == targetUuid;
      }

      final reqName = req.employeeName.trim().toLowerCase();
      final reqNameAsCode = reqName.replaceAll('-', '').replaceAll(' ', '');
      final reqCodeClean = req.employeeCode.trim().toLowerCase().replaceAll('-', '').replaceAll(' ', '');
      final reqPrefix = req.employeeCode.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');

      bool matchesEmp = false;
      if (normEmpCode.isNotEmpty && reqCodeClean.isNotEmpty) {
        if (reqCodeClean == normEmpCode) {
          matchesEmp = true;
        } else if (targetPrefix.isNotEmpty && reqPrefix.isNotEmpty && targetPrefix != reqPrefix) {
          matchesEmp = false;
        } else {
          final tDigits = normEmpCode.replaceAll(RegExp(r'\D'), '');
          final rDigits = reqCodeClean.replaceAll(RegExp(r'\D'), '');
          matchesEmp = tDigits.isNotEmpty && tDigits == rDigits;
        }
      } else if (employeeId != null && req.employeeId != null && req.employeeId == employeeId) {
        matchesEmp = true;
      } else if (normEmpName.isNotEmpty && reqName == normEmpName) {
        matchesEmp = true;
      } else if (normEmpCode.isNotEmpty && reqNameAsCode == normEmpCode) {
        matchesEmp = true;
      }

      if (!matchesEmp) return false;

      if (startDate != null || endDateExclusive != null) {
        final reqDate = DateTime.tryParse(req.createdAt);
        if (reqDate != null) {
          final reqLocal = reqDate.toLocal();
          if (startDate != null) {
            final startLocal = startDate.toLocal();
            if (reqLocal.isBefore(startLocal)) return false;
          }
          if (endDateExclusive != null) {
            final endLocal = endDateExclusive.toLocal();
            if (!reqLocal.isBefore(endLocal)) return false;
          }
        }
      }

      return true;
    }).toList();
  }

  // 3-Table Payout & Deferred Ledger Operations
  @override
  Future<List<IncentivePayoutLedger>> getPayoutLedgersForEmployee(
    int employeeId, {
    String? employeeUuid,
  }) async {
    final targetUuid = (employeeUuid ?? '').trim();
    final docsById = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
    if (targetUuid.isNotEmpty) {
      final uuidSnap = await _payoutLedgers
          .where('employee_uuid', isEqualTo: targetUuid)
          .get();
      for (final d in uuidSnap.docs) {
        docsById[d.id] = d;
      }
    }
    final snapshot = await _payoutLedgers
        .where('employee_id', isEqualTo: employeeId)
        .get();
    for (final d in snapshot.docs) {
      final docUuid = (d.data()['employee_uuid'] ?? '').toString().trim();
      if (targetUuid.isNotEmpty && docUuid.isNotEmpty && docUuid != targetUuid) {
        continue;
      }
      docsById.putIfAbsent(d.id, () => d);
    }
    final result = docsById.values
        .map((doc) => _ledger(doc.data(), doc.id))
        .toList();
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  @override
  Future<List<IncentivePayoutLedger>> getAllPayoutLedgers() async {
    final snapshot = await _payoutLedgers.get();
    final result = snapshot.docs
        .map((doc) => _ledger(doc.data(), doc.id))
        .toList();
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  @override
  Stream<List<IncentivePayoutLedger>> watchPayoutLedgersForEmployee(
    int employeeId, {
    String? employeeUuid,
  }) {
    final targetUuid = (employeeUuid ?? '').trim();
    final baseQuery = targetUuid.isNotEmpty
        ? _payoutLedgers.where('employee_uuid', isEqualTo: targetUuid)
        : _payoutLedgers.where('employee_id', isEqualTo: employeeId);
    return baseQuery.snapshots().map((snapshot) {
      final result = snapshot.docs
          .map((doc) => _ledger(doc.data(), doc.id))
          .toList();
      result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return result;
    });
  }

  @override
  Future<void> savePayoutLedger(IncentivePayoutLedger ledger) async {
    final identity = await _resolveEmployeeIdentity(
      employeeId: ledger.employeeId,
      employeeUuid: ledger.employeeUuid,
    );
    final enriched = identity.uuid.isNotEmpty && ledger.employeeUuid.isEmpty
        ? ledger.copyWith(employeeUuid: identity.uuid)
        : ledger;
    final keyPart = enriched.employeeUuid.isNotEmpty
        ? enriched.employeeUuid
        : enriched.employeeId.toString();
    final docId = enriched.id.isNotEmpty
        ? enriched.id
        : 'ledger_${keyPart}_${enriched.earnedCycle.replaceAll(' ', '_')}';
    final data = Map<String, dynamic>.from(enriched.toMap());
    data['id'] = docId;
    data['updated_at'] = FieldValue.serverTimestamp();
    await _payoutLedgers.doc(docId).set(data, SetOptions(merge: true));
  }

  @override
  Future<void> markPayoutLedgersReleased({
    required List<String> ledgerIds,
    required String releaseCycle,
    required DateTime releasedAt,
    int? payrollRecordId,
  }) async {
    if (ledgerIds.isEmpty) return;
    final batch = _firestore.batch();
    for (final id in ledgerIds) {
      final docRef = _payoutLedgers.doc(id);
      final updateData = <String, dynamic>{
        'status': 'Released',
        'release_cycle': releaseCycle,
        'released_at': releasedAt.toIso8601String(),
        'updated_at': FieldValue.serverTimestamp(),
      };
      if (payrollRecordId != null) {
        updateData['payroll_record_id'] = payrollRecordId;
      }
      batch.set(docRef, updateData, SetOptions(merge: true));
    }
    await batch.commit();
  }
}

