import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/features/asset_management/data/firebase_asset_assignment_repository.dart';
import 'package:flutter_application_1/features/asset_management/domain/asset_assignment.dart';
import 'package:flutter_application_1/features/asset_management/domain/asset_return_request.dart';
import 'package:flutter_application_1/features/asset_management/domain/asset_transfer_request.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_application_1/features/exit_management/data/firebase_exit_repository.dart';
import 'package:flutter_application_1/features/exit_management/domain/exit_model.dart';
import 'package:flutter_application_1/features/notifications/data/firebase_notification_repository.dart';
import 'package:flutter_application_1/features/notifications/domain/app_notification.dart';
import 'package:flutter_application_1/features/task_management/data/firebase_task_repository.dart';
import 'package:flutter_application_1/features/task_management/domain/task_item.dart';
import 'package:flutter_application_1/features/time_clocking/data/firebase_clocking_repository.dart';
import 'package:flutter_application_1/features/time_clocking/domain/clock_entry.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryFirestore implements FirebaseFirestore {
  final Map<String, Map<String, Map<String, dynamic>>> store = {};

  Map<String, Map<String, dynamic>> col(String path) =>
      store.putIfAbsent(path, () => {});

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _MemCollectionRef(this, path);

  @override
  WriteBatch batch() => _MemBatch();

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _MemTx();
    final res = await transactionHandler(tx);
    tx.commit();
    return res;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemTx implements Transaction {
  final List<void Function()> _ops = [];

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<String, dynamic> data,
  ) {
    final ref = documentReference as _MemDocRef;
    _ops.add(() => ref.update(data));
    return this;
  }

  void commit() {
    for (final op in _ops) {
      op();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemBatch implements WriteBatch {
  final List<void Function()> _ops = [];

  @override
  void set<T>(
    DocumentReference<T> document,
    T data, [
    SetOptions? options,
  ]) {
    final ref = document as _MemDocRef;
    final map = Map<String, dynamic>.from(data as Map<String, dynamic>);
    _ops.add(() => ref.set(map, options));
  }

  @override
  Future<void> commit() async {
    for (final op in _ops) {
      op();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemCollectionRef implements CollectionReference<Map<String, dynamic>> {
  _MemCollectionRef(this._db, this._path);
  final _InMemoryFirestore _db;
  final String _path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      _MemDocRef(_db, _path, path ?? 'auto_${_db.col(_path).length + 1}');

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      _MemQuery(_db, _path, [(field.toString(), isEqualTo, whereIn)]);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final docs = _db
        .col(_path)
        .entries
        .map(
          (e) => _MemQueryDocSnapshot(
            _MemDocRef(_db, _path, e.key),
            e.key,
            Map<String, dynamic>.from(e.value),
          ),
        )
        .toList();
    return _MemQuerySnapshot(docs);
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) async* {
    yield await get();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemQuery implements Query<Map<String, dynamic>> {
  _MemQuery(this._db, this._path, this._filters, [this._limitCount]);
  final _InMemoryFirestore _db;
  final String _path;
  final List<(String field, Object? equals, Iterable<Object?>? whereIn)>
      _filters;
  final int? _limitCount;

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      _MemQuery(
        _db,
        _path,
        [..._filters, (field.toString(), isEqualTo, whereIn)],
        _limitCount,
      );

  @override
  Query<Map<String, dynamic>> limit(int limit) =>
      _MemQuery(_db, _path, _filters, limit);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    var entries = _db.col(_path).entries.where((e) {
      for (final (field, equals, whereInVals) in _filters) {
        final v = e.value[field];
        if (whereInVals != null) {
          if (!whereInVals.contains(v)) return false;
        } else if (v != equals) {
          return false;
        }
      }
      return true;
    }).toList();
    if (_limitCount != null && entries.length > _limitCount) {
      entries = entries.take(_limitCount).toList();
    }
    return _MemQuerySnapshot(
      entries
          .map(
            (e) => _MemQueryDocSnapshot(
              _MemDocRef(_db, _path, e.key),
              e.key,
              Map<String, dynamic>.from(e.value),
            ),
          )
          .toList(),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemDocRef implements DocumentReference<Map<String, dynamic>> {
  _MemDocRef(this._db, this._colPath, this._docId);
  final _InMemoryFirestore _db;
  final String _colPath;
  final String _docId;

  @override
  String get id => _docId;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final data = _db.col(_colPath)[_docId];
    return _MemDocSnapshot(
      this,
      _docId,
      data == null ? null : Map<String, dynamic>.from(data),
    );
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    final col = _db.col(_colPath);
    col[_docId] = (options?.merge == true) ? {...(col[_docId] ?? {}), ...data} : data;
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    final col = _db.col(_colPath);
    final existing = Map<String, dynamic>.from(col[_docId] ?? {});
    data.forEach((k, v) => existing[k.toString()] = v);
    col[_docId] = existing;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  _MemDocSnapshot(this._ref, this._id, this._data);
  final _MemDocRef _ref;
  final String _id;
  final Map<String, dynamic>? _data;

  @override
  String get id => _id;

  @override
  DocumentReference<Map<String, dynamic>> get reference => _ref;

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemQueryDocSnapshot implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _MemQueryDocSnapshot(this._ref, this._id, this._data);
  final _MemDocRef _ref;
  final String _id;
  final Map<String, dynamic> _data;

  @override
  String get id => _id;

  @override
  DocumentReference<Map<String, dynamic>> get reference => _ref;

  @override
  bool get exists => true;

  @override
  Map<String, dynamic> data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  _MemQuerySnapshot(this._docs);
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs;

  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => _docs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Employee _emp({
  required int id,
  required String uuid,
  required String code,
  required String name,
}) {
  return Employee(
    id: id,
    employeeUuid: uuid,
    employeeId: code,
    employeeCode: code,
    firstName: name,
    lastName: 'User',
    emailAddress: '${code.toLowerCase()}@example.com',
    phoneNumber: '+91 9876543210',
    gender: 'Male',
    dob: '1995-01-01',
    organizationId: code.startsWith('INGT') ? 'org_ingt' : 'org_igt',
    organizationName: code.startsWith('INGT')
        ? 'INTERNATIONAL GREEN TECHNOLOGY SPC'
        : 'IGREEN TECHNOLOGIES',
    department: 'Engineering',
    designation: 'Engineer',
    employmentType: 'Full-Time',
    joiningDate: '2026-01-01',
    status: 'Active',
    userType: 'SUPER_ADMIN',
  );
}

void main() {
  group('Phase 5 Batch 4: Tasks, Clocking, Notifications, Exit & Assets employee_uuid', () {
    test('Domain models preserve UUID fields across serialization', () {
      final task = TaskItem(
        id: 't1',
        title: 'Inspect',
        projectOrOfficeCode: 'PRJ-1',
        assignedBy: 'Admin',
        assignedTo: 'IGT-0001',
        assignedToUuid: 'uuid-igt-0001',
        assignedByUuid: 'uuid-admin',
      );
      expect(TaskItem.fromMap(task.toMap()).assignedToUuid, equals('uuid-igt-0001'));
      expect(TaskItem.fromMap(task.toMap()).assignedByUuid, equals('uuid-admin'));

      final clk = ClockEntry(
        id: 'c1',
        employeeId: '1',
        employeeUuid: 'uuid-igt-0001',
        entryType: 'WORK',
        startTime: DateTime(2026, 10, 5, 9, 0),
      );
      expect(ClockEntry.fromMap(clk.toMap()).employeeUuid, equals('uuid-igt-0001'));

      final notif = AppNotification(
        id: 'n1',
        title: 'Test',
        message: 'Body',
        type: 'leave_request',
        requiredPermission: '',
        senderId: '1',
        senderUuid: 'uuid-igt-0001',
        senderName: 'Sabarinath',
        route: '/leave',
        createdAt: DateTime.now(),
      );
      expect(AppNotification.fromMap(notif.toMap(), 'n1').senderUuid, equals('uuid-igt-0001'));

      const exitReq = ExitRequest(
        id: 10,
        employeeId: 'IGT-0001',
        employeeUuid: 'uuid-igt-0001',
        employeeName: 'Sabarinath',
        department: 'Eng',
        designation: 'Eng',
        appliedDate: '2026-10-05',
        reason: 'Growth',
        noticeStartDate: '2026-10-05',
        noticeEndDate: '2026-12-04',
        lastWorkingDay: '2026-12-04',
        createdAt: '2026-10-05T09:00:00Z',
      );
      expect(ExitRequest.fromMap(exitReq.toMap()).employeeUuid, equals('uuid-igt-0001'));

      const assign = AssetAssignment(
        id: 1,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeName: 'Sabarinath',
        employeeCode: 'IGT-0001',
        assetTypeId: 2,
        assetTypeName: 'Laptop',
        assignedDate: '2026-10-05',
        description: 'Dev work',
      );
      expect(AssetAssignment.fromMap(assign.toMap()).employeeUuid, equals('uuid-igt-0001'));

      const ret = AssetReturnRequest(
        id: 2,
        assetAssignmentId: 1,
        assetName: 'MacBook',
        assetTypeName: 'Laptop',
        serialNumber: 'SN1',
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeName: 'Sabarinath',
        employeeCode: 'IGT-0001',
        requestDate: '2026-10-06',
        reason: 'Done',
      );
      expect(AssetReturnRequest.fromMap(ret.toMap()).employeeUuid, equals('uuid-igt-0001'));

      const tr = AssetTransferRequest(
        id: 3,
        assetAssignmentId: 1,
        assetName: 'MacBook',
        assetTypeName: 'Laptop',
        serialNumber: 'SN1',
        fromEmployeeId: 1,
        fromEmployeeUuid: 'uuid-igt-0001',
        fromEmployeeName: 'Sabarinath',
        fromEmployeeCode: 'IGT-0001',
        toEmployeeId: 1,
        toEmployeeUuid: 'uuid-ingt-0001',
        toEmployeeName: 'Bala',
        toEmployeeCode: 'INGT-0001',
        transferDate: '2026-10-07',
        reason: 'Handover',
      );
      final trRt = AssetTransferRequest.fromMap(tr.toMap());
      expect(trRt.fromEmployeeUuid, equals('uuid-igt-0001'));
      expect(trRt.toEmployeeUuid, equals('uuid-ingt-0001'));
    });

    test('FirebaseTaskRepository & FirebaseClockingRepository store employee_uuid and isolate duplicate IDs', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
      };
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
      };

      final taskRepo = FirebaseTaskRepository(firestore: fs);
      await taskRepo.createTask(
        TaskItem(
          id: 'task_igt',
          title: 'IGT Task',
          projectOrOfficeCode: 'PRJ-1',
          assignedBy: 'Admin',
          assignedTo: 'IGT-0001',
        ),
      );
      final igtTasks = await taskRepo.getTasks(assignedToUuid: 'uuid-igt-0001');
      final ingtTasks = await taskRepo.getTasks(assignedToUuid: 'uuid-ingt-0001');
      expect(igtTasks.map((t) => t.id), equals(['task_igt']));
      expect(ingtTasks, isEmpty);

      final clkRepo = FirebaseClockingRepository(firestore: fs);
      await clkRepo.startClockEntry(
        ClockEntry(
          id: 'clk_igt_1',
          employeeId: '1',
          employeeUuid: 'uuid-igt-0001',
          entryType: 'LUNCH_BREAK',
          startTime: DateTime(2026, 10, 5, 13, 0),
        ),
      );
      final activeIgt = await clkRepo.getActiveEntry('1', employeeUuid: 'uuid-igt-0001');
      final activeIngt = await clkRepo.getActiveEntry('1', employeeUuid: 'uuid-ingt-0001');
      expect(activeIgt?.id, equals('clk_igt_1'));
      expect(activeIngt, isNull);
    });

    test('FirebaseNotificationRepository, FirebaseExitRepository & FirebaseAssetAssignmentRepository handle employee_uuid cleanly', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
      };

      final notifRepo = FirebaseNotificationRepository(firestore: fs);
      final empIgt = _emp(id: 1, uuid: 'uuid-igt-0001', code: 'IGT-0001', name: 'Sabarinath');
      final empIngt = _emp(id: 1, uuid: 'uuid-ingt-0001', code: 'INGT-0001', name: 'Bala');

      await notifRepo.sendNotification(
        AppNotification(
          id: 'n_shared',
          title: 'Leave',
          message: 'New leave',
          type: 'leave_request',
          requiredPermission: '',
          route: '/leave',
          createdAt: DateTime.now(),
          readByEmployeeIds: const ['uuid-igt-0001'],
        ),
      );
      await notifRepo.saveFcmToken(employee: empIngt, token: 'tok_1', platform: 'web');
      expect(fs.col('fcm_tokens').values.first['employee_uuid'], equals('uuid-ingt-0001'));

      final igtNotifs = await notifRepo.watchNotificationsForUser(currentEmployee: empIgt).first;
      final ingtNotifs = await notifRepo.watchNotificationsForUser(currentEmployee: empIngt).first;
      expect(igtNotifs, isEmpty);
      expect(ingtNotifs.length, equals(1));

      final exitRepo = FirebaseExitRepository(firestore: fs);
      await exitRepo.submitExitRequest(
        const ExitRequest(
          id: 77,
          employeeId: 'INGT-0001',
          employeeName: 'Bala',
          department: 'Sales',
          designation: 'Exec',
          appliedDate: '2026-10-05',
          reason: 'Relocation',
          noticeStartDate: '2026-10-05',
          noticeEndDate: '2026-12-04',
          lastWorkingDay: '2026-12-04',
          createdAt: '2026-10-05T09:00:00Z',
        ),
      );
      final foundExit = await exitRepo.getExitRequestByEmployeeId(
        'INGT-0001',
        employeeUuid: 'uuid-ingt-0001',
      );
      expect(foundExit?.employeeUuid, equals('uuid-ingt-0001'));

      final assetRepo = FirebaseAssetAssignmentRepository(firestore: fs);
      final createdAsset = await assetRepo.addAssignment(
        const AssetAssignment(
          id: 50,
          employeeId: 1,
          employeeCode: 'INGT-0001',
          employeeName: 'Bala',
          assetTypeId: 1,
          assetTypeName: 'Laptop',
          assignedDate: '2026-10-05',
          description: 'Work',
        ),
      );
      expect(createdAsset.employeeUuid, equals('uuid-ingt-0001'));
    });
  });
}
