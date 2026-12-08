import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/features/employee/data/firebase_employee_repository.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryTxFirestore implements FirebaseFirestore {
  final Map<String, Map<String, Map<String, dynamic>>> store = {};

  Map<String, Map<String, dynamic>> _col(String path) =>
      store.putIfAbsent(path, () => {});

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _TxCollectionRef(this, path);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _Tx(this);
    final result = await transactionHandler(tx);
    tx.commit();
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tx implements Transaction {
  _Tx(this._db);
  final _InMemoryTxFirestore _db;
  final List<void Function()> _pendingWrites = [];

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async {
    final ref = documentReference as _TxDocRef;
    final data = _db._col(ref._colPath)[ref._docId];
    return _TxDocSnapshot<T>(
      ref._docId,
      data == null ? null : Map<String, dynamic>.from(data),
    );
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    final ref = documentReference as _TxDocRef;
    final map = Map<String, dynamic>.from(data as Map<String, dynamic>);
    _pendingWrites.add(() {
      final col = _db._col(ref._colPath);
      final existing = col[ref._docId] ?? {};
      final merged = (options?.merge == true) ? {...existing, ...map} : map;
      // Handle basic FieldValue sentinels in tests
      merged.updateAll((k, v) {
        if (v is FieldValue) {
          final str = v.toString();
          if (str.contains('arrayUnion')) {
            return existing[k] is List ? existing[k] : <dynamic>[];
          }
          return DateTime.now().toIso8601String();
        }
        return v;
      });
      col[ref._docId] = merged;
    });
    return this;
  }

  void commit() {
    for (final w in _pendingWrites) {
      w();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TxCollectionRef implements CollectionReference<Map<String, dynamic>> {
  _TxCollectionRef(this._db, this._path);
  final _InMemoryTxFirestore _db;
  final String _path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      _TxDocRef(_db, _path, path ?? 'auto_${_db._col(_path).length + 1}');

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
      _TxQuery(_db, _path, field.toString(), isEqualTo);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final docs = _db
        ._col(_path)
        .entries
        .map(
          (e) => _TxQueryDocSnapshot(
            e.key,
            Map<String, dynamic>.from(e.value),
          ),
        )
        .toList();
    return _TxQuerySnapshot(docs);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TxQuery implements Query<Map<String, dynamic>> {
  _TxQuery(this._db, this._path, this._field, this._equals);
  final _InMemoryTxFirestore _db;
  final String _path;
  final String _field;
  final Object? _equals;

  @override
  Query<Map<String, dynamic>> limit(int limit) => this;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final docs = _db
        ._col(_path)
        .entries
        .where((e) => e.value[_field] == _equals)
        .map(
          (e) => _TxQueryDocSnapshot(
            e.key,
            Map<String, dynamic>.from(e.value),
          ),
        )
        .toList();
    return _TxQuerySnapshot(docs);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TxDocRef implements DocumentReference<Map<String, dynamic>> {
  _TxDocRef(this._db, this._colPath, this._docId);
  final _InMemoryTxFirestore _db;
  final String _colPath;
  final String _docId;

  @override
  String get id => _docId;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final data = _db._col(_colPath)[_docId];
    return _TxDocSnapshot(
      _docId,
      data == null ? null : Map<String, dynamic>.from(data),
    );
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    final col = _db._col(_colPath);
    col[_docId] = (options?.merge == true) ? {...(col[_docId] ?? {}), ...data} : data;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TxDocSnapshot<T> implements DocumentSnapshot<T> {
  _TxDocSnapshot(this._id, this._data);
  final String _id;
  final Map<String, dynamic>? _data;

  @override
  String get id => _id;

  @override
  bool get exists => _data != null;

  @override
  T? data() => _data as T?;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TxQueryDocSnapshot implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _TxQueryDocSnapshot(this._id, this._data);
  final String _id;
  final Map<String, dynamic> _data;

  @override
  String get id => _id;

  @override
  bool get exists => true;

  @override
  Map<String, dynamic> data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TxQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  _TxQuerySnapshot(this._docs);
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs;

  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => _docs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Employee _sampleEmp({
  required String empId,
  required String email,
  required String orgName,
  String orgId = '',
}) {
  return Employee(
    id: 0,
    employeeId: empId,
    firstName: 'User',
    lastName: email.split('@').first,
    emailAddress: email,
    phoneNumber: '+91 9876543210',
    gender: 'Male',
    dob: '1995-01-01',
    organizationId: orgId,
    organizationName: orgName,
    department: 'Engineering',
    designation: 'Engineer',
    employmentType: 'Full-Time',
    joiningDate: '2026-01-01',
    status: 'Active',
  );
}

void main() {
  group('Phase 3: Organisation-based transactional employee code generation', () {
    test('getNextEmployeeId preview is read-only and addEmployee prevents preview collisions via Firestore transaction', () async {
      final fs = _InMemoryTxFirestore();
      fs._col('organizations')['org_igt'] = {
        'name': 'IGREEN TECHNOLOGIES',
        'employee_prefix': 'IGT',
      };
      fs._col('organizations')['org_ingt'] = {
        'name': 'INTERNATIONAL GREEN TECHNOLOGY SPC',
        'employee_prefix': 'INGT',
      };
      fs._col('employee_sequences')['IGT'] = {
        'prefix': 'IGT',
        'last_number': 218,
      };
      fs._col('employee_sequences')['INGT'] = {
        'prefix': 'INGT',
        'last_number': 2,
      };

      final repo = FirebaseEmployeeRepository(firestore: fs);

      // 1. Read-only preview does NOT increment the counter
      final preview1 = await repo.getNextEmployeeId(prefix: 'IGT');
      final preview2 = await repo.getNextEmployeeId(prefix: 'IGT');
      expect(preview1, equals('IGT-0219'));
      expect(preview2, equals('IGT-0219'));
      expect(fs._col('employee_sequences')['IGT']!['last_number'], equals(218));

      // 2. Admin A and Admin B both submit with previewed 'IGT-0219'
      final empA = await repo.addEmployee(
        _sampleEmp(
          empId: preview1,
          email: 'a@igreen.com',
          orgName: 'IGREEN TECHNOLOGIES',
          orgId: 'org_igt',
        ),
      );
      final empB = await repo.addEmployee(
        _sampleEmp(
          empId: preview2,
          email: 'b@igreen.com',
          orgName: 'IGREEN TECHNOLOGIES',
          orgId: 'org_igt',
        ),
      );

      expect(empA.employeeId, equals('IGT-0219'));
      expect(empA.employeeCode, equals('IGT-0219'));
      expect(empB.employeeId, equals('IGT-0220'));
      expect(empB.employeeCode, equals('IGT-0220'));
      expect(fs._col('employee_sequences')['IGT']!['last_number'], equals(220));

      // 3. Separate org uses its own INGT sequence independently
      final omanEmp = await repo.addEmployee(
        _sampleEmp(
          empId: '',
          email: 'oman@igreen.com',
          orgName: 'INTERNATIONAL GREEN TECHNOLOGY SPC',
          orgId: 'org_ingt',
        ),
      );
      expect(omanEmp.employeeId, equals('INGT-0003'));
      expect(omanEmp.employeeCode, equals('INGT-0003'));
      expect(fs._col('employee_sequences')['INGT']!['last_number'], equals(3));
      expect(fs._col('employee_sequences')['IGT']!['last_number'], equals(220));
    });

    test('in-memory concurrent addEmployee calls never duplicate employee codes', () async {
      final repo = FirebaseEmployeeRepository(isInMemory: true);
      final results = await Future.wait([
        repo.addEmployee(
          _sampleEmp(empId: '', email: 'u1@igreen.com', orgName: 'IGREEN TECHNOLOGIES'),
        ),
        repo.addEmployee(
          _sampleEmp(empId: '', email: 'u2@igreen.com', orgName: 'IGREEN TECHNOLOGIES'),
        ),
        repo.addEmployee(
          _sampleEmp(empId: '', email: 'u3@igreen.com', orgName: 'IGREEN TECHNOLOGIES'),
        ),
      ]);

      final codes = results.map((e) => e.employeeCode).toSet();
      expect(codes, equals({'IGT-0001', 'IGT-0002', 'IGT-0003'}));
    });
  });
}
