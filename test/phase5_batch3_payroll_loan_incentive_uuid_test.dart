import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_application_1/features/incentive/data/firebase_incentive_repository.dart';
import 'package:flutter_application_1/features/incentive/domain/incentive_payout_ledger.dart';
import 'package:flutter_application_1/features/incentive/domain/incentive_request.dart';
import 'package:flutter_application_1/features/incentive/domain/incentive_settings.dart';
import 'package:flutter_application_1/features/loan/data/firebase_loan_repository.dart';
import 'package:flutter_application_1/features/loan/domain/employee_loan.dart';
import 'package:flutter_application_1/features/payroll/data/firebase_payroll_repository.dart';
import 'package:flutter_application_1/features/payroll/domain/payroll.dart';
import 'package:flutter_application_1/features/payroll/services/payroll_calculation_service.dart';
import 'package:flutter_application_1/features/project_incentive/data/repositories/firebase_project_incentive_repository.dart';
import 'package:flutter_application_1/features/project_incentive/domain/models/project_incentive_record.dart';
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
  );
}

void main() {
  group('Phase 5 Batch 3: Payroll, Loan, Incentive & Project Incentive employee_uuid', () {
    test('Domain models preserve employee_uuid & assigned_employee_uuids across serialization', () {
      const pay = PayrollRecord(
        id: 1,
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        employeeName: 'Sabarinath',
        month: 'October 2026',
        presentDays: 20,
        lateDays: 0,
        absentDays: 0,
        leaveDays: 0,
        basicPay: 20000,
        hra: 10000,
        educationAllowance: 0,
        specialAllowance: 5000,
        pf: 1800,
        tax: 0,
        netSalary: 33200,
        status: 'Processed',
      );
      final payRt = PayrollRecord.fromMap(pay.toMap());
      expect(payRt.employeeUuid, equals('uuid-igt-0001'));
      expect(payRt.employeeCode, equals('IGT-0001'));
      expect(pay.copyWith(employeeUuid: 'uuid-p2').employeeUuid, equals('uuid-p2'));

      const loan = EmployeeLoan(
        id: 1,
        loanId: 'LN001',
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeName: 'Bala',
        employeeCustomId: 'INGT-0001',
        department: 'Sales',
        designation: 'Exec',
        loanType: 'Personal Loan',
        loanAmount: 10000,
        loanDate: '2026-10-01',
        disbursementDate: '2026-10-01',
        purpose: 'Medical',
        installments: 5,
        emiAmount: 2000,
        firstDeductionMonth: 'October 2026',
        lastDeductionMonth: 'February 2027',
        totalRepayableAmount: 10000,
        requestedBy: 'Bala',
        status: 'Active',
        remainingBalance: 10000,
      );
      expect(EmployeeLoan.fromMap(loan.toMap()).employeeUuid, equals('uuid-ingt-0001'));
      expect(loan.copyWith(employeeUuid: 'uuid-l2').employeeUuid, equals('uuid-l2'));

      const pause = LoanEmiPauseRequest(
        requestId: 'REQ_1',
        loanId: 'LN001',
        employeeId: 1,
        employeeUuid: 'uuid-ingt-0001',
        employeeName: 'Bala',
        month: 'November 2026',
        reason: 'Festival',
        requestedAt: '2026-10-15T10:00:00Z',
      );
      expect(LoanEmiPauseRequest.fromMap(pause.toMap()).employeeUuid, equals('uuid-ingt-0001'));

      final incReq = IncentiveRequest(
        id: 9,
        requestId: 'INC-1',
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
        employeeName: 'Sabarinath',
        designation: 'Operator',
        site: 'Tambaram',
        productName: 'Pipe',
        meters: 100,
        rate: 5,
        amount: 500,
        createdAt: '2026-10-10T10:00:00Z',
      );
      expect(IncentiveRequest.fromMap(incReq.toMap()).employeeUuid, equals('uuid-igt-0001'));
      expect(IncentiveRequest.fromMap(incReq.toMap()).employeeCode, equals('IGT-0001'));

      const ledger = IncentivePayoutLedger(
        id: 'ledger_1',
        employeeId: 1,
        employeeUuid: 'uuid-igt-0001',
        employeeName: 'Sabarinath',
        earnedCycle: 'October 2026',
        totalEarnedAmount: 1000,
        immediateAmount: 500,
        deferredAmount: 500,
        createdAt: '2026-10-31T10:00:00Z',
      );
      expect(IncentivePayoutLedger.fromMap(ledger.toMap()).employeeUuid, equals('uuid-igt-0001'));

      final projInc = ProjectIncentiveRecord(
        id: 'inc_1',
        projectId: 'p1',
        projectCode: 'PRJ-01',
        projectName: 'Site A',
        clientName: 'Client',
        assignedEmployeeIds: const ['IGT-0001'],
        assignedEmployeeUuids: const ['uuid-igt-0001'],
        calculatedAt: DateTime(2026, 10, 10),
      );
      expect(
        ProjectIncentiveRecord.fromJson(projInc.toJson()).assignedEmployeeUuids,
        equals(['uuid-igt-0001']),
      );
    });

    test('FirebasePayrollRepository saves employee_uuid and isolates duplicate id=1 records', () async {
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

      final repo = FirebasePayrollRepository(firestore: fs);
      await repo.savePayrollRecord(
        const PayrollRecord(
          id: 0,
          employeeId: 1,
          employeeCode: 'IGT-0001',
          employeeName: 'Sabarinath',
          month: 'October 2026',
          presentDays: 22,
          lateDays: 0,
          absentDays: 0,
          leaveDays: 0,
          basicPay: 20000,
          hra: 10000,
          educationAllowance: 0,
          specialAllowance: 5000,
          pf: 1800,
          tax: 0,
          netSalary: 33200,
          status: 'Processed',
        ),
      );
      await repo.savePayrollRecord(
        const PayrollRecord(
          id: 0,
          employeeId: 1,
          employeeUuid: 'uuid-ingt-0001',
          employeeCode: 'INGT-0001',
          employeeName: 'Bala',
          month: 'October 2026',
          presentDays: 20,
          lateDays: 0,
          absentDays: 2,
          leaveDays: 0,
          basicPay: 18000,
          hra: 9000,
          educationAllowance: 0,
          specialAllowance: 4500,
          pf: 1620,
          tax: 0,
          netSalary: 29880,
          status: 'Processed',
        ),
      );

      final igtRec = await repo.getPayrollRecordForEmployee(
        1,
        'October 2026',
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );
      final ingtList = await repo.getPayrollRecordsForEmployee(
        1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );

      expect(igtRec, isNotNull);
      expect(igtRec!.employeeUuid, equals('uuid-igt-0001'));
      expect(ingtList.length, equals(1));
      expect(ingtList.first.employeeUuid, equals('uuid-ingt-0001'));
    });

    test('FirebaseLoanRepository isolates duplicate id=1 loans by employee_uuid and preserves pause UUID', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['INGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-ingt-0001',
        'employee_code': 'INGT-0001',
      };

      final repo = FirebaseLoanRepository(firestore: fs);
      await repo.saveLoan(
        const EmployeeLoan(
          id: 1,
          loanId: 'LN001',
          employeeId: 1,
          employeeName: 'Bala',
          employeeCustomId: 'INGT-0001',
          department: 'Sales',
          designation: 'Exec',
          loanType: 'Personal Loan',
          loanAmount: 10000,
          loanDate: '2026-10-01',
          disbursementDate: '2026-10-01',
          purpose: 'Medical',
          installments: 5,
          emiAmount: 2000,
          firstDeductionMonth: 'October 2026',
          lastDeductionMonth: 'February 2027',
          totalRepayableAmount: 10000,
          requestedBy: 'Bala',
          status: 'Active',
          remainingBalance: 10000,
        ),
      );

      final ingtLoans = await repo.getLoansForEmployee(
        1,
        employeeUuid: 'uuid-ingt-0001',
        employeeCode: 'INGT-0001',
      );
      final igtActive = await repo.getActiveLoanForEmployee(
        1,
        'October 2026',
        employeeUuid: 'uuid-igt-0001',
        employeeCode: 'IGT-0001',
      );

      expect(ingtLoans.length, equals(1));
      expect(ingtLoans.first.employeeUuid, equals('uuid-ingt-0001'));
      expect(igtActive, isNull);
    });

    test('FirebaseIncentiveRepository & PayrollCalculationService isolate incentives and ledgers by employee_uuid', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
      };
      final repo = FirebaseIncentiveRepository(firestore: fs);

      await repo.createRequest(
        IncentiveRequest(
          id: 501,
          requestId: 'INC-501',
          employeeId: 1,
          employeeCode: 'IGT-0001',
          employeeName: 'Sabarinath',
          designation: 'Operator',
          site: 'Tambaram',
          productName: 'Pipe',
          meters: 100,
          rate: 10,
          amount: 1000,
          approvedAmount: 1000,
          status: 'Approved',
          createdAt: '2026-10-05T10:00:00Z',
        ),
      );

      final empIgt = _emp(id: 1, uuid: 'uuid-igt-0001', code: 'IGT-0001', name: 'Sabarinath');
      final empIngt = _emp(id: 1, uuid: 'uuid-ingt-0001', code: 'INGT-0001', name: 'Bala');

      final approvedIgt = await repo.getApprovedRequestsForEmployee(
        employeeId: 1,
        employeeUuid: empIgt.employeeUuid,
        employeeCode: empIgt.employeeId,
      );
      final approvedIngt = await repo.getApprovedRequestsForEmployee(
        employeeId: 1,
        employeeUuid: empIngt.employeeUuid,
        employeeCode: empIngt.employeeId,
      );
      expect(approvedIgt.length, equals(1));
      expect(approvedIngt, isEmpty);

      final period = const PayrollSettings().getPayrollPeriod(2026, 10);
      final calcIngt = PayrollCalculationService.calculateIncentives(
        employee: empIngt,
        requests: approvedIgt,
        period: period,
        cycleMonth: 'October 2026',
        incentiveSettings: const IncentiveSettings(),
      );
      expect(calcIngt.totalEarnedIncentive, equals(0.0));
    });

    test('FirebaseProjectIncentiveRepository backfills assigned_employee_uuids on save', () async {
      final fs = _InMemoryFirestore();
      fs.col('employees')['IGT-0001'] = {
        'id': 1,
        'employee_uuid': 'uuid-igt-0001',
        'employee_code': 'IGT-0001',
      };
      final repo = FirebaseProjectIncentiveRepository(firestore: fs);
      await repo.saveIncentiveRecord(
        ProjectIncentiveRecord(
          id: 'inc_p1',
          projectId: 'p1',
          projectCode: 'PRJ-01',
          projectName: 'Site A',
          clientName: 'Client',
          assignedEmployeeIds: const ['IGT-0001'],
          calculatedAt: DateTime(2026, 10, 10),
        ),
      );
      expect(
        fs.col('project_incentive_records')['inc_p1']?['assigned_employee_uuids'],
        equals(['uuid-igt-0001']),
      );
    });
  });
}
