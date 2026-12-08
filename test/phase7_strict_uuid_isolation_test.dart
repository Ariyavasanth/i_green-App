import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/features/attendance/data/firebase_attendance_correction_repository.dart';
import 'package:flutter_application_1/features/attendance/data/firebase_attendance_repository.dart';
import 'package:flutter_application_1/features/attendance/domain/attendance_correction_request.dart';
import 'package:flutter_application_1/features/attendance/domain/attendance_status_helper.dart';
import 'package:flutter_application_1/features/attendance_management/data/firebase_attendance_management_repository.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_application_1/features/incentive/data/firebase_incentive_repository.dart';
import 'package:flutter_application_1/features/incentive/domain/incentive_request.dart';
import 'package:flutter_application_1/features/incentive/domain/incentive_settings.dart';
import 'package:flutter_application_1/features/leave/data/firebase_leave_repository.dart';
import 'package:flutter_application_1/features/on_duty/data/firebase_on_duty_repository.dart';
import 'package:flutter_application_1/features/payroll/domain/payroll.dart';
import 'package:flutter_application_1/features/payroll/services/payroll_calculation_service.dart';
import 'package:flutter_application_1/features/payroll/services/payroll_upload_parser.dart';
import 'package:flutter_application_1/features/permission/data/firebase_permission_repository.dart';
import 'package:flutter_application_1/features/time_clocking/data/firebase_clocking_repository.dart';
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
  void update(DocumentReference<Object?> document, Map<Object, Object?> data) {
    final ref = document as _MemDocRef;
    final map = data.map((k, v) => MapEntry(k.toString(), v));
    _ops.add(() => ref.update(map));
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
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      Stream.fromFuture(get());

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
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      Stream.fromFuture(get());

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
    col[_docId] =
        (options?.merge == true) ? {...(col[_docId] ?? {}), ...data} : data;
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    final col = _db.col(_colPath);
    final existing = col[_docId] ?? {};
    final mapped = data.map((k, v) => MapEntry(k.toString(), v));
    col[_docId] = {...existing, ...mapped};
  }

  @override
  Future<void> delete() async {
    _db.col(_colPath).remove(_docId);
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
  required String firstName,
  String lastName = 'User',
}) {
  return Employee(
    id: id,
    employeeUuid: uuid,
    employeeId: code,
    employeeCode: code,
    firstName: firstName,
    lastName: lastName,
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
  group('Phase 7 — Strict Identity Isolation & Collision Removal', () {
    test('AttendanceStatusHelper.matchesEmployeeIdentity blocks cross-prefix & UUID conflicts on shared id=1', () {
      final igtEmp = _emp(
        id: 1,
        uuid: 'uuid-igt-0001',
        code: 'IGT-0001',
        firstName: 'C S',
        lastName: 'Saravanan',
      );
      final ingtEmp = _emp(
        id: 1,
        uuid: 'uuid-ingt-0001',
        code: 'INGT-0001',
        firstName: 'Ajin',
        lastName: 'Thavasimuthu',
      );

      // Same UUID matches; different UUID fails even if code & id match
      expect(
        AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: igtEmp,
          candidateUuid: 'uuid-igt-0001',
          candidateCode: 'INGT-0001',
          candidateId: 1,
        ),
        isTrue,
      );
      expect(
        AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: ingtEmp,
          candidateUuid: 'uuid-igt-0001',
          candidateCode: 'INGT-0001',
          candidateId: 1,
        ),
        isFalse,
      );

      // Even when candidate UUID is empty, IGT-0001 NEVER matches INGT-0001
      expect(
        AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: ingtEmp,
          candidateUuid: '',
          candidateCode: 'IGT-0001',
          candidateId: 1,
        ),
        isFalse,
      );

      // Same prefix zero-padding alias still resolves safely
      expect(
        AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: _emp(id: 5, uuid: 'uuid-5', code: 'IGT-0005', firstName: 'Test'),
          candidateUuid: '',
          candidateCode: 'IGT-5',
          candidateId: 5,
        ),
        isTrue,
      );
    });

    test('FirebaseAttendanceRepository.markAttendance isolates writes and does not overwrite foreign id=1 legacy doc', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'employee_id': 'IGT-0001',
        'status': 'Active',
      };
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'employee_id': 'INGT-0001',
        'status': 'Active',
      };
      // Seed IGT-0001's legacy numeric doc
      fs.col('attendance_records')['1_20261001'] = {
        'employee_id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'employee_name': 'C S Saravanan',
        'date': '01-10-2026',
        'status': 'Present',
      };

      final repo = FirebaseAttendanceRepository(firestore: fs);
      await repo.markAttendance(
        employeeId: 1,
        employeeCode: 'INGT-0001',
        employeeName: 'Ajin Thavasimuthu',
        date: '01-10-2026',
        time: '09:05:00 AM',
        verificationStatus: 'Face Verified',
        similarityScore: 0.99,
        status: 'Present',
      );

      // INGT write creates INGT-0001_20261001 and leaves IGT's 1_20261001 untouched
      expect(fs.col('attendance_records')['INGT-0001_20261001']?['employee_uuid'], equals('uuid-ingt-0001'));
      expect(fs.col('attendance_records')['1_20261001']?['employee_uuid'], equals('uuid-igt-0001'));
      expect(fs.col('attendance_records')['1_20261001']?['employee_code'], equals('IGT-0001'));
    });

    test('FirebaseAttendanceCorrectionRepository isolates submission and reopen without touching foreign id=1 record', () async {
      final fs = _InMemoryFirestore();
      fs.col('attendance_records')['1_20261001'] = {
        'employee_id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'employee_name': 'C S Saravanan',
        'date': '2026-10-01',
        'check_in_time': '09:00 AM',
        'check_out_time': '06:00 PM',
        'status': 'Present',
      };
      fs.col('attendance_records')['INGT-0001_20261001'] = {
        'employee_id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'employee_name': 'Ajin Thavasimuthu',
        'date': '2026-10-01',
        'check_in_time': '09:10 AM',
        'check_out_time': '12:00 PM',
        'status': 'Checked Out',
      };

      final repo = FirebaseAttendanceCorrectionRepository(firestore: fs);
      final req = AttendanceCorrectionRequest(
        id: 'uuid-ingt-0001_20261001_correction',
        employeeId: 1,
        employeeCode: 'INGT-0001',
        employeeUuid: 'uuid-ingt-0001',
        employeeName: 'Ajin Thavasimuthu',
        date: '2026-10-01',
        accidentalCheckOutTime: '12:00 PM',
        activityType: 'Lunch Break',
        startTime: '12:00 PM',
        description: 'Accidental checkout before lunch',
        submittedAt: DateTime(2026, 10, 1, 13),
      );
      await repo.submitRequest(req);

      expect(
        fs.col('attendance_correction_requests').containsKey('uuid-ingt-0001_20261001_correction'),
        isTrue,
      );
      expect(
        fs.col('attendance_correction_requests').containsKey('1_20261001_correction'),
        isFalse,
      );

      await repo.approveAndReopenShift(
        request: req,
        resumedCheckInTime: '01:00 PM',
        reviewedBy: 'Admin',
      );

      // Only INGT-0001's record was reopened; 1_20261001 (IGT-0001) stayed intact
      expect(fs.col('attendance_records')['INGT-0001_20261001']?['check_out_time'], equals(''));
      expect(fs.col('attendance_records')['1_20261001']?['check_out_time'], equals('06:00 PM'));
      expect(fs.col('attendance_records')['1_20261001']?['employee_uuid'], equals('uuid-igt-0001'));
    });

    test('FirebaseAttendanceManagementRepository isolates queries and deletes by employeeUuid on shared id=1', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'status': 'Active',
      };
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'status': 'Active',
      };
      fs.col('attendance_records')['1_01102026'] = {
        'id': 10,
        'employee_id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'employee_name': 'C S Saravanan',
        'date': '01-10-2026',
        'status': 'Present',
      };
      fs.col('attendance_records')['INGT-0001_01102026'] = {
        'id': 11,
        'employee_id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'employee_name': 'Ajin Thavasimuthu',
        'date': '01-10-2026',
        'status': 'Late',
      };

      final mgmt = FirebaseAttendanceManagementRepository(firestore: fs);
      final ingtList = await mgmt.getAllAttendanceRecords(
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );
      expect(ingtList.length, equals(1));
      expect(ingtList.first.employeeUuid, equals('uuid-ingt-0001'));

      final ingtStreamList = await mgmt
          .watchAllAttendanceRecords(
            employeeId: 1,
            employeeUuid: 'uuid-ingt-0001',
            employeeCode: 'INGT-0001',
          )
          .first;
      expect(ingtStreamList.length, equals(1));
      expect(ingtStreamList.first.employeeCode, equals('INGT-0001'));

      await mgmt.deleteAttendanceRecord(
        1,
        '01-10-2026',
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );
      expect(fs.col('attendance_records').containsKey('INGT-0001_01102026'), isFalse);
      expect(fs.col('attendance_records').containsKey('1_01102026'), isTrue);
    });

    test('Leave, Permission & OnDuty repositories never leak empty-UUID docs when UUID filter is provided with id=0', () async {
      final fs = _InMemoryFirestore();
      fs.col('leave_balances')['1_casual_leave'] = {
        'id': 1,
        'employee_id': 1,
        'employee_code': 'IGT-0001',
        'leave_type': 'Casual Leave',
        'allowed_leaves': 12.0,
        'used_leaves': 2.0,
        'available_leaves': 10.0,
      };
      fs.col('permission_requests')['perm_1'] = {
        'id': 1,
        'employee_id': 1,
        'employee_name': 'Legacy',
        'employee_code': 'IGT-0001',
        'department': 'Eng',
        'date': '2026-10-05T00:00:00.000',
        'from_time': '10:00 AM',
        'to_time': '11:00 AM',
        'duration_minutes': 60,
        'permission_type': 'lateArrival',
        'reason': 'Traffic',
        'status': 'approved',
        'submitted_at': '2026-10-04T09:00:00.000',
      };
      fs.col('on_duty_assignments')['od_1'] = {
        'id': 1,
        'employee_id': 1,
        'employee_code': 'IGT-0001',
        'employee_name': 'Legacy',
        'od_type': 'Client Visit',
        'purpose': 'Support',
        'destination': 'Chennai',
        'date': '05-10-2026',
        'status': 'ASSIGNED',
      };

      final leaveRepo = FirebaseLeaveRepository(firestore: fs);
      final ingtBalances = await leaveRepo.getLeaveBalances(
        1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );
      expect(ingtBalances, isEmpty);

      final permRepo = FirebasePermissionRepository(firestore: fs);
      final permLeak = await permRepo.getEmployeeRequests(
        0,
        employeeUuid: 'uuid-ingt-0001',
      );
      expect(permLeak, isEmpty);

      final odRepo = FirebaseOnDutyRepository(firestore: fs);
      final odAllLeak = await odRepo.getAllAssignments(
        employeeUuid: 'uuid-ingt-0001',
      );
      final odActiveLeak = await odRepo.getActiveAssignmentForEmployee(
        0,
        employeeUuid: 'uuid-ingt-0001',
      );
      expect(odAllLeak, isEmpty);
      expect(odActiveLeak, isNull);
    });

    test('PayrollUploadParser, PayrollCalculationService, Incentive & Clocking block prefix and first-name collisions', () async {
      final empIgt = _emp(
        id: 1,
        uuid: 'uuid-igt-0001',
        code: 'IGT-0001',
        firstName: 'Saravanan',
        lastName: 'C S',
      );
      final empSaravanan2 = _emp(
        id: 12,
        uuid: 'uuid-saravanan-12',
        code: 'IGT-0012',
        firstName: 'Saravanan',
        lastName: 'M',
      );

      // 1. Payroll upload parser: CSV row for INGT-0001 must NOT match IGT-0001 (id=1)
      const csvContent = 'Employee ID,Employee Name,Bonus\nINGT-0001,Ajin Thavasimuthu,500\n';
      final report = await PayrollUploadParser.parseAndValidate(
        bytes: Uint8List.fromList(utf8.encode(csvContent)),
        fileName: 'payroll.csv',
        allowedEmployees: [empIgt],
      );
      expect(report.validRows, isEmpty);
      expect(report.invalidRows.length, equals(1));

      // 2. PayrollCalculationService: incentive for empIgt ("Saravanan C S") must NOT match empSaravanan2 ("Saravanan M") by firstName
      final reqForIgt1 = IncentiveRequest(
        id: 901,
        requestId: 'INC-901',
        employeeId: null,
        employeeCode: '',
        employeeName: 'Saravanan C S',
        designation: 'Admin',
        site: 'HQ',
        productName: 'Solar',
        meters: 10,
        rate: 100,
        amount: 1000,
        approvedAmount: 1000,
        status: 'Approved',
        createdAt: '2026-10-05T10:00:00Z',
      );
      final period = const PayrollSettings().getPayrollPeriod(2026, 10);
      final calcForEmp12 = PayrollCalculationService.calculateIncentives(
        employee: empSaravanan2,
        requests: [reqForIgt1],
        period: period,
        cycleMonth: 'October 2026',
        incentiveSettings: const IncentiveSettings(),
      );
      expect(calcForEmp12.totalEarnedIncentive, equals(0.0));

      // 3. FirebaseIncentiveRepository: cross-prefix IGT-0001 request with id=1 must NOT leak into INGT-0001 query even without request UUID
      final fs = _InMemoryFirestore();
      fs.col('incentive_requests')['INC-1'] = {
        'id': 1,
        'request_id': 'INC-1',
        'employee_id': 1,
        'employee_code': 'IGT-0001',
        'employee_name': 'C S Saravanan',
        'designation': 'Admin',
        'site': 'HQ',
        'product_name': 'Solar',
        'meters': 10,
        'rate': 100,
        'amount': 1000,
        'approved_amount': 1000,
        'status': 'Approved',
        'created_at': '2026-10-05T10:00:00Z',
      };
      final incRepo = FirebaseIncentiveRepository(firestore: fs);
      final ingtApproved = await incRepo.getApprovedRequestsForEmployee(
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );
      expect(ingtApproved, isEmpty);

      // 4. FirebaseClockingRepository: targetEmpId 'INGT-0001' must NOT match 'IGT-0001' entries via stripped digits
      fs.col('time_clockings')['clk_1'] = {
        'id': 'clk_1',
        'employee_id': 'IGT-0001',
        'employee_code': 'IGT-0001',
        'entry_type': 'WORK',
        'start_time': '2026-10-05T09:00:00.000',
      };
      final clkRepo = FirebaseClockingRepository(firestore: fs);
      final ingtClockings = await clkRepo.getClockEntries(employeeId: 'INGT-0001');
      expect(ingtClockings, isEmpty);
    });
  });
}
