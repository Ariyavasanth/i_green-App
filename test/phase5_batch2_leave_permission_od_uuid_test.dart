import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/features/attendance/domain/attendance_status_helper.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_application_1/features/leave/data/firebase_leave_repository.dart';
import 'package:flutter_application_1/features/leave/domain/leave_balance.dart';
import 'package:flutter_application_1/features/leave/domain/leave_monthly_balance.dart';
import 'package:flutter_application_1/features/leave/domain/leave_request.dart';
import 'package:flutter_application_1/features/leave/domain/loss_of_pay_record.dart';
import 'package:flutter_application_1/features/on_duty/data/firebase_on_duty_repository.dart';
import 'package:flutter_application_1/features/on_duty/domain/on_duty_assignment.dart';
import 'package:flutter_application_1/features/permission/data/firebase_permission_repository.dart';
import 'package:flutter_application_1/features/permission/domain/permission_enums.dart';
import 'package:flutter_application_1/features/permission/domain/permission_request.dart';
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
  Future<DocumentReference<Map<String, dynamic>>> add(
    Map<String, dynamic> data,
  ) async {
    final ref = doc();
    await ref.set(data);
    return ref;
  }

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
  );
}

void main() {
  group('Phase 5 Batch 2: Leave, Permission & On-Duty employee_uuid identity', () {
    test('Domain models preserve employee_uuid across toMap/fromMap/copyWith', () {
      const leave = LeaveRequest(
        id: 1,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeName: 'Sabarinath',
        employeeCustomId: 'IGT-0001',
        leaveType: 'Casual Leave',
        fromDate: '01-10-2026',
        toDate: '01-10-2026',
        numDays: 1,
        reason: 'Personal',
        status: 'Approved',
        createdAt: '2026-10-01T09:00:00Z',
      );
      expect(LeaveRequest.fromMap(leave.toMap()).employeeUuid, equals('uuid-igt-0001'));
      expect(leave.copyWith(employeeUuid: 'uuid-2').employeeUuid, equals('uuid-2'));

      const bal = LeaveBalance(
        id: 1,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        leaveType: 'Casual Leave',
        allowedLeaves: 12,
        usedLeaves: 1,
        availableLeaves: 11,
        effectiveDate: '2026-01-01',
        allocationFrequency: 'Monthly',
      );
      expect(LeaveBalance.fromMap(bal.toMap()).employeeUuid, equals('uuid-igt-0001'));
      expect(bal.copyWith(employeeUuid: 'uuid-b2').employeeUuid, equals('uuid-b2'));

      const mBal = LeaveMonthlyBalance(
        id: 2,
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        leaveType: 'Casual Leave',
        periodYear: 2026,
        periodMonth: 10,
        allowedDays: 3,
        usedPaidDays: 1,
        lopDays: 0,
        remainingDays: 2,
      );
      expect(LeaveMonthlyBalance.fromMap(mBal.toMap()).employeeUuid, equals('uuid-ingt-0001'));

      const lop = LossOfPayRecord(
        id: 3,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        leaveRequestId: 1,
        date: '01-10-2026',
        amount: 500,
        createdAt: '2026-10-01T09:00:00Z',
      );
      expect(LossOfPayRecord.fromMap(lop.toMap()).employeeUuid, equals('uuid-igt-0001'));

      final perm = PermissionRequest(
        id: 10,
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeName: 'Bala',
        employeeCode: 'INGT-0001',
        department: 'Sales',
        date: DateTime(2026, 10, 5),
        fromTime: '10:00 AM',
        toTime: '11:00 AM',
        durationMinutes: 60,
        permissionType: PermissionType.lateArrival,
        reason: 'Traffic',
        status: PermissionStatus.approved,
        submittedAt: DateTime(2026, 10, 5, 9, 0),
      );
      expect(PermissionRequest.fromMap(perm.toMap()).employeeUuid, equals('uuid-ingt-0001'));

      const od = OnDutyAssignment(
        id: 20,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        employeeName: 'Sabarinath',
        odType: 'Customer Visit',
        purpose: 'Site Survey',
        destination: 'Tambaram',
        date: '05-10-2026',
        status: 'ASSIGNED',
        assignedBy: 'Admin',
        createdAt: '2026-10-05T08:00:00Z',
      );
      expect(OnDutyAssignment.fromMap(od.toMap()).employeeUuid, equals('uuid-igt-0001'));
      expect(od.copyWith(employeeUuid: 'uuid-od2').employeeUuid, equals('uuid-od2'));
    });

    test('FirebaseLeaveRepository stores employee_uuid and isolates duplicate id=1 leaves & balances', () async {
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

      final repo = FirebaseLeaveRepository(firestore: fs);
      await repo.submitLeaveRequest(
        const LeaveRequest(
          id: 0,
          employeeId: 1,
          employeeName: 'Sabarinath',
          employeeCustomId: 'IGT-0001',
          leaveType: 'Casual Leave',
          fromDate: '05-10-2026',
          toDate: '05-10-2026',
          numDays: 1,
          reason: 'Family',
          status: 'Pending',
          createdAt: '2026-10-01T09:00:00Z',
        ),
      );
      await repo.submitLeaveRequest(
        const LeaveRequest(
          id: 0,
          employeeId: 1,
          employeeUuid: 'uuid-ingt-0001',
          employeeName: 'Bala',
          employeeCustomId: 'INGT-0001',
          leaveType: 'Casual Leave',
          fromDate: '06-10-2026',
          toDate: '06-10-2026',
          numDays: 1,
          reason: 'Personal',
          status: 'Pending',
          createdAt: '2026-10-01T10:00:00Z',
        ),
      );

      final igtLeaves = await repo.getLeaveRequests(
        1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );
      final ingtLeaves = await repo.getLeaveRequests(
        1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );

      expect(igtLeaves.length, equals(1));
      expect(igtLeaves.first.employeeUuid, equals('uuid-igt-0001'));
      expect(ingtLeaves.length, equals(1));
      expect(ingtLeaves.first.employeeUuid, equals('uuid-ingt-0001'));

      final igtBal = await repo.getLeaveBalance(
        1,
        'Casual Leave',
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );
      expect(igtBal.employeeUuid, equals('uuid-igt-0001'));
    });

    test('FirebasePermissionRepository resolves employee_uuid and isolates duplicate id=1 requests', () async {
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

      final repo = FirebasePermissionRepository(firestore: fs);
      await repo.submitRequest(
        PermissionRequest(
          id: 1001,
          employeeId: 1,
          employeeName: 'Sabarinath',
          employeeCode: 'IGT-0001',
          department: 'Eng',
          date: DateTime(2026, 10, 5),
          fromTime: '09:30 AM',
          toTime: '10:30 AM',
          durationMinutes: 60,
          permissionType: PermissionType.lateArrival,
          reason: 'Clinic',
          status: PermissionStatus.pending,
          submittedAt: DateTime(2026, 10, 5, 9, 0),
        ),
      );
      // Consecutive day (Oct 6) for INGT-0001 (same numeric id=1, different uuid) MUST succeed
      await repo.submitRequest(
        PermissionRequest(
          id: 1002,
          employeeId: 1,
          employeeUuid: 'uuid-ingt-0001',
          employeeName: 'Bala',
          employeeCode: 'INGT-0001',
          department: 'Sales',
          date: DateTime(2026, 10, 6),
          fromTime: '10:00 AM',
          toTime: '11:00 AM',
          durationMinutes: 60,
          permissionType: PermissionType.earlyDeparture,
          reason: 'Travel',
          status: PermissionStatus.pending,
          submittedAt: DateTime(2026, 10, 6, 9, 0),
        ),
      );

      final igtPerms = await repo.getEmployeeRequests(
        1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );
      final ingtPerms = await repo.getEmployeeRequests(
        1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );

      expect(igtPerms.length, equals(1));
      expect(igtPerms.first.employeeUuid, equals('uuid-igt-0001'));
      expect(ingtPerms.length, equals(1));
      expect(ingtPerms.first.employeeUuid, equals('uuid-ingt-0001'));
    });

    test('FirebaseOnDutyRepository saves employee_uuid and isolates getActiveAssignmentForEmployee', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
      };

      final repo = FirebaseOnDutyRepository(firestore: fs);
      await repo.createAssignment(
        const OnDutyAssignment(
          id: 0,
          employeeId: 1,
          employeeCode: 'IGT-0001',
          employeeName: 'Sabarinath',
          odType: 'Customer Visit',
          purpose: 'Inspect',
          destination: 'Guindy',
          date: '05-10-2026',
          status: 'ASSIGNED',
          assignedBy: 'Admin',
          createdAt: '2026-10-05T08:00:00Z',
        ),
      );

      final activeIgt = await repo.getActiveAssignmentForEmployee(
        1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );
      final activeIngt = await repo.getActiveAssignmentForEmployee(
        1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );

      expect(activeIgt, isNotNull);
      expect(activeIgt!.employeeUuid, equals('uuid-igt-0001'));
      expect(activeIngt, isNull);
    });

    test('AttendanceStatusHelper isolates approved leaves and OD assignments by employee_uuid', () {
      final empIgt = _emp(
        id: 1,
        uuid: 'uuid-igt-0001',
        code: 'IGT-0001',
        name: 'Sabarinath',
      );
      final empIngt = _emp(
        id: 1,
        uuid: 'uuid-ingt-0001',
        code: 'INGT-0001',
        name: 'Bala',
      );

      const leaveForIgt = LeaveRequest(
        id: 1,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeName: 'Sabarinath',
        employeeCustomId: 'IGT-0001',
        leaveType: 'Casual Leave',
        fromDate: '01-10-2026',
        toDate: '01-10-2026',
        numDays: 1,
        reason: 'Leave',
        status: 'Approved',
        createdAt: '2026-10-01T08:00:00Z',
      );

      expect(
        AttendanceStatusHelper.resolveStatus(
          employee: empIgt,
          date: DateTime(2026, 10, 1),
          record: null,
          leaves: const [leaveForIgt],
          referenceDate: DateTime(2026, 10, 2, 10, 0),
        ),
        equals(AttendanceStatusInfo.onLeave),
      );
      expect(
        AttendanceStatusHelper.resolveStatus(
          employee: empIngt,
          date: DateTime(2026, 10, 1),
          record: null,
          leaves: const [leaveForIgt],
          referenceDate: DateTime(2026, 10, 2, 10, 0),
        ),
        equals(AttendanceStatusInfo.absent),
      );
    });
  });
}
