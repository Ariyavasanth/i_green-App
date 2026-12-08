import 'package:cloud_firestore/cloud_firestore.dart';

import '../domain/asset_assignment.dart';
import '../domain/asset_assignment_repository.dart';
import '../domain/asset_transfer_request.dart';
import '../domain/asset_return_request.dart';

class FirebaseAssetAssignmentRepository implements AssetAssignmentRepository {
  final FirebaseFirestore _firestore;

  FirebaseAssetAssignmentRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _ref =>
      _firestore.collection('asset_assignments');
  CollectionReference<Map<String, dynamic>> get _transferRef =>
      _firestore.collection('asset_transfer_requests');
  CollectionReference<Map<String, dynamic>> get _returnRef =>
      _firestore.collection('asset_return_requests');

  @override
  Future<List<AssetAssignment>> getAssignments() async {
    try {
      final snapshot = await _ref.get();
      final assignments = snapshot.docs
          .map((doc) => AssetAssignment.fromMap(doc.data(), doc.id))
          .toList();
      assignments.sort((a, b) {
        final dateCmp = b.assignedDate.compareTo(a.assignedDate);
        if (dateCmp != 0) return dateCmp;
        return b.id.compareTo(a.id);
      });
      return assignments;
    } catch (e) {
      return [];
    }
  }

  Future<String> _resolveEmployeeUuid({
    int employeeId = 0,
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
  Future<AssetAssignment> addAssignment(AssetAssignment assignment) async {
    try {
      final nowStr = DateTime.now().toIso8601String();
      final docRef = _ref.doc();
      final assignedId = assignment.id != 0
          ? assignment.id
          : (DateTime.now().millisecondsSinceEpoch & 0x7FFFFFFF);
      final resolvedUuid = await _resolveEmployeeUuid(
        employeeId: assignment.employeeId,
        employeeUuid: assignment.employeeUuid,
        employeeCode: assignment.employeeCode,
      );

      final newAssignment = assignment.copyWith(
        id: assignedId,
        employeeUuid: resolvedUuid.isNotEmpty ? resolvedUuid : assignment.employeeUuid,
        createdAt: assignment.createdAt ?? nowStr,
      );

      final data = newAssignment.toMap();
      data['created_at'] = nowStr;
      data['updated_at'] = FieldValue.serverTimestamp();

      await docRef.set(data, SetOptions(merge: true));
      return newAssignment;
    } catch (_) {
      return assignment;
    }
  }

  @override
  Future<void> addAssignments(List<AssetAssignment> assignments) async {
    if (assignments.isEmpty) return;
    try {
      final batch = _firestore.batch();
      final nowStr = DateTime.now().toIso8601String();
      for (var i = 0; i < assignments.length; i++) {
        final assignment = assignments[i];
        final docRef = _ref.doc();
        final assignedId = assignment.id != 0
            ? assignment.id
            : ((DateTime.now().millisecondsSinceEpoch + i) & 0x7FFFFFFF);
        final resolvedUuid = await _resolveEmployeeUuid(
          employeeId: assignment.employeeId,
          employeeUuid: assignment.employeeUuid,
          employeeCode: assignment.employeeCode,
        );

        final newAssignment = assignment.copyWith(
          id: assignedId,
          employeeUuid: resolvedUuid.isNotEmpty ? resolvedUuid : assignment.employeeUuid,
          createdAt: assignment.createdAt ?? nowStr,
        );

        final data = newAssignment.toMap();
        data['created_at'] = nowStr;
        data['updated_at'] = FieldValue.serverTimestamp();
        batch.set(docRef, data, SetOptions(merge: true));
      }
      await batch.commit();
    } catch (e) {
      // Fallback: write individually if batch fails
      for (var i = 0; i < assignments.length; i++) {
        try {
          await addAssignment(assignments[i]);
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> updateAssignment(AssetAssignment assignment) async {
    try {
      final snapshot = await _ref
          .where('id', isEqualTo: assignment.id)
          .limit(1)
          .get();
      String docId = snapshot.docs.isNotEmpty
          ? snapshot.docs.first.id
          : assignment.id.toString();
      final data = assignment.toMap();
      data['updated_at'] = FieldValue.serverTimestamp();
      await _ref.doc(docId).set(data, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> deleteAssignment(int id) async {
    try {
      final snapshot = await _ref.where('id', isEqualTo: id).limit(1).get();
      if (snapshot.docs.isNotEmpty) {
        await _ref.doc(snapshot.docs.first.id).delete();
        return;
      }
      await _ref.doc(id.toString()).delete();
    } catch (_) {}
  }

  @override
  Future<List<AssetTransferRequest>> getTransferRequests() async {
    final snapshot = await _transferRef.get();
    final requests = snapshot.docs
        .map((d) => AssetTransferRequest.fromMap(d.data(), d.id))
        .toList();
    requests.sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
    return requests;
  }

  @override
  Future<AssetTransferRequest> createTransferRequest(
    AssetTransferRequest request,
  ) async {
    final doc = _transferRef.doc();
    final fromUuid = await _resolveEmployeeUuid(
      employeeId: request.fromEmployeeId,
      employeeUuid: request.fromEmployeeUuid,
      employeeCode: request.fromEmployeeCode,
    );
    final toUuid = await _resolveEmployeeUuid(
      employeeId: request.toEmployeeId,
      employeeUuid: request.toEmployeeUuid,
      employeeCode: request.toEmployeeCode,
    );
    final created = request.copyWith(
      id: request.id == 0 ? doc.id.hashCode & 0x7fffffff : request.id,
      fromEmployeeUuid: fromUuid.isNotEmpty ? fromUuid : request.fromEmployeeUuid,
      toEmployeeUuid: toUuid.isNotEmpty ? toUuid : request.toEmployeeUuid,
      createdAt: DateTime.now().toIso8601String(),
    );
    await doc.set(created.toMap());
    return created;
  }

  @override
  Future<void> updateTransferRequest(AssetTransferRequest request) async {
    try {
      final snapshot = await _transferRef
          .where('id', isEqualTo: request.id)
          .limit(1)
          .get();
      String docId = snapshot.docs.isNotEmpty
          ? snapshot.docs.first.id
          : request.id.toString();
      final data = request.toMap();
      data['updated_at'] = FieldValue.serverTimestamp();
      await _transferRef.doc(docId).set(data, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> cancelTransferRequest(int id) async {
    try {
      final snapshot = await _transferRef.where('id', isEqualTo: id).limit(1).get();
      if (snapshot.docs.isNotEmpty) {
        await snapshot.docs.first.reference.update({
          'status': 'Cancelled',
          'responded_at': DateTime.now().toIso8601String(),
          'updated_at': FieldValue.serverTimestamp(),
        });
        return;
      }
      await _transferRef.doc(id.toString()).set({
        'status': 'Cancelled',
        'responded_at': DateTime.now().toIso8601String(),
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> respondToTransferRequest(
    AssetTransferRequest request, {
    required bool approve,
  }) async {
    final requestQuery = await _transferRef
        .where('id', isEqualTo: request.id)
        .limit(1)
        .get();
    if (requestQuery.docs.isEmpty)
      throw StateError('Transfer request was not found.');
    final requestDoc = requestQuery.docs.first.reference;
    final assignmentQuery = await _ref
        .where('id', isEqualTo: request.assetAssignmentId)
        .limit(1)
        .get();
    if (approve && assignmentQuery.docs.isEmpty)
      throw StateError('Asset assignment was not found.');
    await _firestore.runTransaction((transaction) async {
      if (approve) {
        transaction.update(assignmentQuery.docs.first.reference, {
          'employee_id': request.toEmployeeId,
          if (request.toEmployeeUuid.isNotEmpty) 'employee_uuid': request.toEmployeeUuid,
          'employee_name': request.toEmployeeName,
          'employee_code': request.toEmployeeCode,
          'assigned_date': request.transferDate,
          'description': request.reason,
          'status': 'Assigned',
          'transferred_from':
              '${request.fromEmployeeName}${request.fromEmployeeCode.isEmpty ? '' : ' (${request.fromEmployeeCode})'}',
          'transfer_date': request.transferDate,
          'maintenance_address': null,
          'maintenance_contact': null,
          'maintenance_given_date': null,
          'maintenance_return_date': null,
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
      transaction.update(requestDoc, {
        'status': approve ? 'Approved' : 'Rejected',
        'responded_at': DateTime.now().toIso8601String(),
      });
    });
  }

  @override
  Future<List<AssetReturnRequest>> getReturnRequests() async {
    try {
      final snapshot = await _returnRef.get();
      final requests = snapshot.docs
          .map((d) => AssetReturnRequest.fromMap(d.data(), d.id))
          .toList();
      requests.sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
      return requests;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<AssetReturnRequest> createReturnRequest(
    AssetReturnRequest request,
  ) async {
    final doc = _returnRef.doc();
    final resolvedUuid = await _resolveEmployeeUuid(
      employeeId: request.employeeId,
      employeeUuid: request.employeeUuid,
      employeeCode: request.employeeCode,
    );
    final created = request.copyWith(
      id: request.id == 0 ? doc.id.hashCode & 0x7fffffff : request.id,
      employeeUuid: resolvedUuid.isNotEmpty ? resolvedUuid : request.employeeUuid,
      createdAt: DateTime.now().toIso8601String(),
    );
    await doc.set(created.toMap());
    return created;
  }

  @override
  Future<void> respondToReturnRequest(
    AssetReturnRequest request, {
    required bool approve,
  }) async {
    final requestQuery = await _returnRef
        .where('id', isEqualTo: request.id)
        .limit(1)
        .get();
    if (requestQuery.docs.isEmpty)
      throw StateError('Return request was not found.');
    final requestDoc = requestQuery.docs.first.reference;
    final assignmentQuery = await _ref
        .where('id', isEqualTo: request.assetAssignmentId)
        .limit(1)
        .get();
    if (approve && assignmentQuery.docs.isEmpty)
      throw StateError('Asset assignment was not found.');

    await _firestore.runTransaction((transaction) async {
      if (approve) {
        transaction.update(assignmentQuery.docs.first.reference, {
          'status': 'Returned',
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
      transaction.update(requestDoc, {
        'status': approve ? 'Approved' : 'Rejected',
        'responded_at': DateTime.now().toIso8601String(),
      });
    });
  }
}
