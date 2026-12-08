import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_application_1/features/attendance/data/firebase_attendance_repository.dart';
import 'package:flutter_application_1/features/attendance/domain/attendance_correction_request.dart';
import 'package:flutter_application_1/features/attendance/domain/attendance_record.dart';
import 'package:flutter_application_1/features/attendance/domain/attendance_status_helper.dart';
import 'package:flutter_application_1/features/attendance_management/data/firebase_attendance_management_repository.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_application_1/features/site_visit_attendance/data/firebase_site_visit_attendance_repository.dart';
import 'package:flutter_application_1/features/site_visit_attendance/domain/site_visit_record.dart';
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

class _FakeStorage implements FirebaseStorage {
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
  group('Phase 5 Batch 1: Attendance & Site Visit employee_uuid identity', () {
    test('AttendanceRecord, AttendanceCorrectionRequest, and SiteVisitRecord preserve employee_uuid across toMap/fromMap/copyWith', () {
      final rec = AttendanceRecord(
        id: 101,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        employeeName: 'Sabarinath',
        date: '2026-10-01',
        time: '09:00 AM',
        status: 'Present',
        verificationStatus: 'Face Verified',
        similarityScore: 0.99,
      );
      final recRoundTrip = AttendanceRecord.fromMap(rec.toMap());
      expect(recRoundTrip.employeeUuid, equals('uuid-igt-0001'));
      expect(recRoundTrip.employeeCode, equals('IGT-0001'));
      expect(rec.copyWith(employeeUuid: 'uuid-updated').employeeUuid, equals('uuid-updated'));

      final corr = AttendanceCorrectionRequest(
        id: 'corr_1',
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
        employeeName: 'Bala',
        department: 'Sales',
        date: '2026-10-01',
        accidentalCheckOutTime: '01:00 PM',
        activityType: 'Lunch Break',
        startTime: '01:00 PM',
        description: 'Accidental checkout',
        submittedAt: DateTime(2026, 10, 1, 13, 5),
      );
      final corrRoundTrip = AttendanceCorrectionRequest.fromMap(corr.toMap(), 'corr_1');
      expect(corrRoundTrip.employeeUuid, equals('uuid-ingt-0001'));

      final visit = SiteVisitRecord(
        id: 55,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        employeeName: 'Sabarinath',
        siteName: 'Site Alpha',
        visitDate: '01-10-2026',
        visitTime: '10:30 AM',
        photoUrl: '',
        latitude: 11.0,
        longitude: 77.0,
        address: 'Coimbatore',
        notes: 'Inspection',
        createdAt: '2026-10-01T10:30:00Z',
      );
      final visitRoundTrip = SiteVisitRecord.fromMap(visit.toMap());
      expect(visitRoundTrip.employeeUuid, equals('uuid-igt-0001'));
      expect(visitRoundTrip.employeeCode, equals('IGT-0001'));
      expect(visit.copyWith(employeeUuid: 'uuid-v2').employeeUuid, equals('uuid-v2'));
    });

    test('AttendanceStatusHelper prioritizes employee_uuid and blocks cross-employee id collisions', () {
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

      final igtRecord = AttendanceRecord(
        id: 1,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        employeeName: 'Sabarinath',
        date: '2026-10-01',
        time: '09:00 AM',
        checkInTime: '09:00 AM',
        checkOutTime: '06:00 PM',
        status: 'Present',
        verificationStatus: 'Face Verified',
        similarityScore: 0.99,
      );

      final statusForIgt = AttendanceStatusHelper.resolveStatus(
        employee: empIgt,
        date: DateTime(2026, 10, 1),
        record: igtRecord,
        referenceDate: DateTime(2026, 10, 2, 10, 0),
      );
      final statusForIngtWithIgtRecord = AttendanceStatusHelper.resolveStatus(
        employee: empIngt,
        date: DateTime(2026, 10, 1),
        record: igtRecord,
        referenceDate: DateTime(2026, 10, 2, 10, 0),
      );

      expect(statusForIgt, equals(AttendanceStatusInfo.present));
      expect(statusForIngtWithIgtRecord, equals(AttendanceStatusInfo.absent));
    });

    test('FirebaseAttendanceRepository writes employee_uuid and isolates duplicate id=1 records via employee_uuid', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'employee_id': 'IGT-0001',
        'first_name': 'Sabarinath',
        'last_name': 'S',
        'status': 'Active',
      };
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'employee_id': 'INGT-0001',
        'first_name': 'Bala',
        'last_name': 'K',
        'status': 'Active',
      };

      final repo = FirebaseAttendanceRepository(firestore: fs);
      await repo.markAttendance(
        employeeId: 1,
        employeeName: 'Sabarinath',
        employeeCode: 'IGT-0001',
        date: '2026-10-01',
        time: '09:05 AM',
        verificationStatus: 'Face Verified',
        similarityScore: 0.95,
        status: 'Present',
      );
      await repo.markAttendance(
        employeeId: 1,
        employeeName: 'Bala',
        employeeCode: 'INGT-0001',
        date: '2026-10-01',
        time: '09:10 AM',
        verificationStatus: 'Face Verified',
        similarityScore: 0.95,
        status: 'Late',
      );

      expect(
        fs.col('attendance_records')['IGT-0001_20261001']?['employee_uuid'],
        equals('uuid-igt-0001'),
      );
      expect(
        fs.col('attendance_records')['INGT-0001_20261001']?['employee_uuid'],
        equals('uuid-ingt-0001'),
      );

      final igtList = await repo.getAttendanceRecordsForEmployee(
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );
      final ingtList = await repo.getAttendanceRecordsForEmployee(
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );

      expect(igtList.length, equals(1));
      expect(igtList.first.employeeUuid, equals('uuid-igt-0001'));
      expect(ingtList.length, equals(1));
      expect(ingtList.first.employeeUuid, equals('uuid-ingt-0001'));
    });

    test('FirebaseSiteVisitAttendanceRepository populates and queries employee_uuid with legacy fallback', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
        'employee_id': 'IGT-0001',
      };
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'employee_id': 'INGT-0001',
      };
      // Legacy record with no employee_uuid
      fs.col('site_visit_records')['legacy_1'] = {
        'id': 9001,
        'employee_id': 1,
        'employee_name': 'Sabarinath',
        'site_name': 'Legacy Site',
        'visit_date': '01-10-2026',
        'visit_time': '08:00 AM',
        'photo_url': '',
        'latitude': 11.0,
        'longitude': 77.0,
        'address': '',
        'notes': '',
        'created_at': '2026-10-01T08:00:00Z',
      };

      final repo = FirebaseSiteVisitAttendanceRepository(
        firestore: fs,
        storage: _FakeStorage(),
      );

      await repo.saveVisit(
        const SiteVisitRecord(
          id: 0,
          employeeId: 1,
          employeeUuid: 'uuid-ingt-0001',
          employeeCode: 'INGT-0001',
          employeeName: 'Bala',
          siteName: 'INGT Site',
          visitDate: '01-10-2026',
          visitTime: '11:00 AM',
          photoUrl: '',
          latitude: 11.0,
          longitude: 77.0,
          address: '',
          notes: '',
          createdAt: '2026-10-01T11:00:00Z',
        ),
      );

      final ingtVisits = await repo.getVisitsForEmployee(
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
        visitDate: '01-10-2026',
      );
      expect(
        ingtVisits.map((v) => v.siteName),
        containsAll(['INGT Site', 'Legacy Site']),
      );

      final igtVisits = await repo.getVisitsForEmployee(
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        visitDate: '01-10-2026',
      );
      expect(igtVisits.any((v) => v.siteName == 'INGT Site'), isFalse);
      expect(igtVisits.any((v) => v.siteName == 'Legacy Site'), isTrue);
    });

    test('FirebaseAttendanceManagementRepository saveOrOverrideAttendance and bulkMarkAttendance store employee_uuid', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
        'employee_id': 'INGT-0001',
      };

      final mgmtRepo = FirebaseAttendanceManagementRepository(firestore: fs);
      await mgmtRepo.saveOrOverrideAttendance(
        const AttendanceRecord(
          id: 0,
          employeeId: 1,
          employeeCode: 'INGT-0001',
          employeeName: 'Bala',
          date: '2026-10-02',
          time: '09:00 AM',
          checkInTime: '09:00 AM',
          checkOutTime: '06:00 PM',
          status: 'Completed',
          verificationStatus: 'Admin Override',
          similarityScore: 1.0,
        ),
      );

      expect(
        fs.col('attendance_records')['INGT-0001_20261002']?['employee_uuid'],
        equals('uuid-ingt-0001'),
      );
    });
  });
}
