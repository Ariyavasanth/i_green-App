import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../../organization/domain/column_preference.dart';
import '../domain/candidate_response.dart';
import '../domain/correction_request.dart';
import '../domain/employee.dart';
import '../domain/employee_repository.dart';
import '../domain/registration_link.dart';

typedef SetEmployeePasswordCallback =
    Future<bool> Function({
      required String employeeId,
      required String password,
    });

class FirebaseEmployeeRepository implements EmployeeRepository {
  final FirebaseFirestore? _customFirestore;
  final FirebaseStorage? _customStorage;
  final bool _isInMemory;
  final SetEmployeePasswordCallback? _onSetEmployeePassword;
  final List<Employee> _memoryEmployees = [];
  final Map<String, int> _memorySequences = {};

  FirebaseEmployeeRepository({
    FirebaseFirestore? firestore,
    FirebaseStorage? storage,
    bool isInMemory = false,
    SetEmployeePasswordCallback? onSetEmployeePassword,
  }) : _customFirestore = firestore,
       _customStorage = storage,
       _isInMemory = isInMemory,
       _onSetEmployeePassword = onSetEmployeePassword;

  static bool _hasFirebaseApp() {
    try {
      return Firebase.apps.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool get isInMemory =>
      _isInMemory || (_customFirestore == null && !_hasFirebaseApp());

  FirebaseFirestore get _firestore =>
      _customFirestore ?? FirebaseFirestore.instance;

  FirebaseStorage get _storage => _customStorage ?? FirebaseStorage.instance;

  CollectionReference<Map<String, dynamic>> get _employeesRef =>
      _firestore.collection('employees');

  CollectionReference<Map<String, dynamic>> get _sequencesRef =>
      _firestore.collection('employee_sequences');

  CollectionReference<Map<String, dynamic>> get _registrationLinksRef =>
      _firestore.collection('registration_links');

  CollectionReference<Map<String, dynamic>> get _candidateResponsesRef =>
      _firestore.collection('candidate_responses');

  CollectionReference<Map<String, dynamic>> get _correctionRequestsRef =>
      _firestore.collection('correction_requests');

  CollectionReference<Map<String, dynamic>> get _columnPreferencesRef =>
      _firestore.collection('column_preferences');

  /// In-memory cache for fast, zero-delay module navigation
  static List<Employee>? _cachedEmployees;
  static DateTime? _cachedEmployeesTimestamp;
  static const Duration _memoryCacheDuration = Duration(minutes: 5);

  /// Tracks documents already healed in the current session to avoid infinite write/listener feedback loops
  static final Set<String> _healedDocs = {};

  /// Invalidate the employee memory cache
  static void invalidateEmployeeCache() {
    _cachedEmployees = null;
    _cachedEmployeesTimestamp = null;
  }

  /// Safely fetches a DocumentSnapshot with cache-first and timeout protection.
  /// Resolves in milliseconds from local IndexedDB cache when available, preventing
  /// UI stalls on iOS Safari PWA cold starts or reconnecting WebChannels.
  Future<DocumentSnapshot<T>> _safeGetDoc<T>(
    DocumentReference<T> ref, {
    int maxRetries = 2,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    // 1. Try local cache first for instant response
    try {
      final cacheSnap = await ref
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(milliseconds: 300));
      if (cacheSnap.exists && cacheSnap.data() != null) {
        return cacheSnap;
      }
    } catch (_) {}

    // 2. Fetch from server with timeout protection against stalled WebChannel/IndexedDB locks
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        return await ref.get().timeout(timeout);
      } catch (e) {
        // Fallback to cache if server timed out
        try {
          final fallback = await ref.get(const GetOptions(source: Source.cache));
          if (fallback.exists && fallback.data() != null) {
            return fallback;
          }
        } catch (_) {}

        if (attempt == maxRetries) {
          try {
            return await ref
                .get(const GetOptions(source: Source.server))
                .timeout(const Duration(seconds: 4));
          } catch (_) {
            rethrow;
          }
        }
        await Future.delayed(Duration(milliseconds: 200 * attempt));
      }
    }
    return await ref.get(const GetOptions(source: Source.server));
  }

  /// Safely fetches a QuerySnapshot with cache-first and timeout protection.
  /// Resolves in milliseconds from local IndexedDB cache when available, preventing
  /// UI stalls on iOS Safari PWA cold starts or reconnecting WebChannels.
  Future<QuerySnapshot<T>> _safeGetQuery<T>(
    Query<T> query, {
    int maxRetries = 2,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    // 1. Try local cache first for instant response
    try {
      final cacheSnap = await query
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(milliseconds: 300));
      if (cacheSnap.docs.isNotEmpty) {
        return cacheSnap;
      }
    } catch (_) {}

    // 2. Fetch from server with timeout protection
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        return await query.get().timeout(timeout);
      } catch (e) {
        // Fallback to cache if server timed out
        try {
          final fallback =
              await query.get(const GetOptions(source: Source.cache));
          if (fallback.docs.isNotEmpty) {
            return fallback;
          }
        } catch (_) {}

        if (attempt == maxRetries) {
          try {
            return await query
                .get(const GetOptions(source: Source.server))
                .timeout(const Duration(seconds: 4));
          } catch (_) {
            rethrow;
          }
        }
        await Future.delayed(Duration(milliseconds: 200 * attempt));
      }
    }
    return await query.get(const GetOptions(source: Source.server));
  }

  /// Safely commits a WriteBatch with retry logic for transient browser/network drops.
  Future<void> _safeCommitBatch(
    WriteBatch batch, {
    int maxRetries = 3,
  }) async {
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        await batch.commit();
        return;
      } catch (e) {
        final errStr = e.toString().toLowerCase();
        final isRecoverable =
            errStr.contains('indexeddb') ||
            errStr.contains('aborterror') ||
            errStr.contains('unavailable') ||
            errStr.contains('deadline-exceeded');
        if (attempt == maxRetries || !isRecoverable) {
          rethrow;
        }
        await Future.delayed(Duration(milliseconds: 350 * attempt));
      }
    }
  }

  String _folderForEmployee(String employeeId, String role) {
    final normalizedRole = role.trim().isEmpty
        ? 'employees'
        : role.trim().toLowerCase();
    final normalizedId = employeeId.trim().isEmpty
        ? 'unassigned'
        : employeeId.trim();
    return 'employee_management/profiles/$normalizedRole/$normalizedId';
  }

  // Helper: Map Employee object to Firestore document map without client-side secrets.
  Map<String, dynamic> _employeeToFirestore(Employee emp) {
    final sanitizedEmp = emp.copyWith(
      temporaryPassword: '',
      passwordHash: '',
      encryptedPassword: '',
    );
    final map = sanitizedEmp.toMap();
    map.remove('temporary_password');
    map.remove('password_hash');
    map.remove('encrypted_password');

    // Convert list objects into native Firestore Array of Maps instead of raw JSON strings
    map['education_items'] = emp.educationItems.map((e) => e.toMap()).toList();
    map['experience_items'] = emp.experienceItems
        .map((e) => e.toMap())
        .toList();
    map['document_items'] = emp.documentItems.map((e) => e.toMap()).toList();

    map['updated_at'] = FieldValue.serverTimestamp();
    return map;
  }

  /// Returns the integer employee ID, prioritizing legitimate sequence numbers (< 100000).
  /// Preserves the stored id field whenever present; only derives from the doc key as legacy fallback.
  static int resolveEmployeeIntegerId(String docKey, [int? currentId]) {
    // 1. Keep existing legitimate sequence number if already stored in Firestore
    if (currentId != null && currentId > 0 && currentId < 100000) return currentId;

    // 2. Only if missing/unset, derive from numeric portion of docKey as legacy fallback
    final digits = docKey.trim().replaceAll(RegExp(r'\D'), '');
    final num = int.tryParse(digits) ?? 0;
    if (num > 0 && num < 100000) return num;

    if (currentId != null && currentId > 0) return currentId;
    if (num > 0) return num;

    return 1;
  }

  // Helper: Map Firestore document data to Employee object
  Employee _employeeFromFirestore(Map<String, dynamic> map, String docId) {
    final mutableMap = Map<String, dynamic>.from(map);

    // Read permanent immutable UID (stored in document or fallback to permanent docId)
    final storedUid = (mutableMap['employee_uid'] ?? mutableMap['uid'])?.toString().trim() ?? '';
    final resolvedUid = storedUid.isNotEmpty ? storedUid : docId.trim();
    mutableMap['employee_uid'] = resolvedUid;

    final currentId = mutableMap['id'] as int?;
    final resolvedId = resolveEmployeeIntegerId(docId, currentId);
    mutableMap['id'] = resolvedId;

    // Read employeeId / employee_code directly from Firestore, falling back to docId if empty
    final origStoredEmpId = (mutableMap['employee_id'] as String? ?? '').trim();
    final origStoredEmpCode = (mutableMap['employee_code'] as String? ?? '').trim();
    String rawEmpId = origStoredEmpId.isNotEmpty ? origStoredEmpId : origStoredEmpCode;
    if (rawEmpId.isEmpty) {
      rawEmpId = docId.trim();
    }
    // Remove spaces around hyphens if present (e.g. "IGT - 0001" -> "IGT-0001")
    if (rawEmpId.contains(' - ')) {
      rawEmpId = rawEmpId.replaceAll(' - ', '-');
    }
    mutableMap['employee_id'] = rawEmpId;
    if (origStoredEmpCode.isEmpty) {
      mutableMap['employee_code'] = rawEmpId;
    }

    // Convert Firestore native array lists back to JSON strings for domain model compatibility
    if (mutableMap['education_items'] is List) {
      mutableMap['education_list_json'] = jsonEncode(
        mutableMap['education_items'],
      );
    }
    if (mutableMap['experience_items'] is List) {
      mutableMap['experience_list_json'] = jsonEncode(
        mutableMap['experience_items'],
      );
    }
    if (mutableMap['document_items'] is List) {
      mutableMap['document_list_json'] = jsonEncode(
        mutableMap['document_items'],
      );
    }

    return Employee.fromMap(mutableMap);
  }

  @override
  Stream<Employee?> watchEmployee(String emailOrId) {
    final target = emailOrId.trim();
    if (target.isEmpty) return Stream.value(null);

    final lower = target.toLowerCase();
    if (lower == 'admin' || lower == 'super admin' || lower == 'superadmin') {
      return _employeesRef
          .where('is_super_admin', isEqualTo: true)
          .limit(1)
          .snapshots()
          .asyncMap((snap) async {
            if (snap.docs.isNotEmpty) {
              return _employeeFromFirestore(snap.docs.first.data(), snap.docs.first.id);
            }
            // Check memory cache before querying everything
            if (_cachedEmployees != null) {
              final admin = _cachedEmployees!.where((e) => e.isSuperAdmin).firstOrNull;
              if (admin != null) return admin;
            }
            return _superAdminMotherAccount;
          });
    }

    if (target.contains('@')) {
      return _employeesRef
          .where('email_address', isEqualTo: target)
          .snapshots()
          .asyncMap((snapshot) async {
            if (snapshot.docs.isNotEmpty) {
              // Prefer active org-prefixed employee doc (e.g. IGT-, INGT-) over stale EMP-/CAN- docs
              final preferredDoc = snapshot.docs.where((d) {
                final code = ((d.data()['employee_id'] ?? d.id) as String? ?? '')
                    .trim()
                    .toUpperCase();
                return !code.startsWith('EMP-') &&
                    !code.startsWith('CAN-') &&
                    !code.startsWith('PENDING_');
              }).firstOrNull ?? snapshot.docs.first;
              return _employeeFromFirestore(preferredDoc.data(), preferredDoc.id);
            }
            // Fallback to check case-insensitive match from cached employees
            if (_cachedEmployees != null) {
              final emailMatches = _cachedEmployees!
                  .where((e) => e.emailAddress.toLowerCase() == lower)
                  .toList();
              final match = emailMatches.where((e) {
                final code = e.employeeId.trim().toUpperCase();
                return !code.startsWith('EMP-') &&
                    !code.startsWith('CAN-') &&
                    !code.startsWith('PENDING_');
              }).firstOrNull ?? emailMatches.firstOrNull;
              if (match != null) return match;
            }
            return null;
          });
    }

    final docKey = target.toUpperCase();
    return _employeesRef.doc(docKey).snapshots().asyncMap((doc) async {
      if (doc.exists && doc.data() != null) {
        return _employeeFromFirestore(doc.data()!, doc.id);
      }
      try {
        final byEmpId = await _employeesRef
            .where('employee_id', isEqualTo: docKey)
            .limit(1)
            .get()
            .timeout(const Duration(seconds: 3));
        if (byEmpId.docs.isNotEmpty) {
          return _employeeFromFirestore(
              byEmpId.docs.first.data(), byEmpId.docs.first.id);
        }
      } catch (_) {}

      if (_cachedEmployees != null) {
        final t = target.toLowerCase();
        final match = _cachedEmployees!.where((e) {
          return e.employeeId.toLowerCase() == t ||
              e.emailAddress.toLowerCase() == t ||
              e.firstName.toLowerCase() == t ||
              e.fullName.toLowerCase() == t;
        }).firstOrNull;
        if (match != null) return match;
      }
      return null;
    });
  }

  @override
  Future<List<Employee>> getEmployees({bool forceRefresh = false}) async {
    final all = await getAllEmployees(forceRefresh: forceRefresh);
    final result = <Employee>[];

    for (final emp in all) {
      final empIdUpper = emp.employeeId.trim().toUpperCase();
      if (empIdUpper.startsWith('CAN-') || empIdUpper.startsWith('PENDING_')) {
        continue;
      }
      final s = emp.status.trim().toLowerCase();
      if (s != 'archived' && s != 'deleted') {
        var updated = emp;
        if (s.isEmpty || s == 'draft' || s == 'submitted') {
          updated = emp.copyWith(status: 'Active');
        }
        result.add(updated);
      }
    }

    result.sort((a, b) {
      final numA = int.tryParse(a.employeeId.replaceAll(RegExp(r'[^0-9]'), '')) ?? a.id;
      final numB = int.tryParse(b.employeeId.replaceAll(RegExp(r'[^0-9]'), '')) ?? b.id;
      if (numA != numB) return numA.compareTo(numB);
      return a.employeeId.compareTo(b.employeeId);
    });

    return result;
  }

  /// Restores status to Active for full EMP- employees in Firestore background task
  Future<void> _fixEmployeeStatuses(List<Employee> employees) async {
    try {
      for (final emp in employees) {
        final docId = emp.employeeId.isNotEmpty
            ? emp.employeeId
            : (emp.id != 0 ? emp.id.toString() : '');
        if (docId.isNotEmpty) {
          await _employeesRef.doc(docId).set({
            'status': 'Active',
            'updated_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      }
    } catch (_) {}
  }

  /// Assigns proper EMP- IDs to employees in the background without blocking the UI.
  Future<void> _fixEmployeeIds(List<Employee> employees) async {
    try {
      for (final emp in employees) {
        final newEmpId = await _generateNextEmployeeId();
        final updated = emp.copyWith(employeeId: newEmpId, status: 'Active');
        await updateEmployee(updated);
      }
    } catch (_) {
      // Non-critical — ignore errors, will retry on next load
    }
  }

  Future<void> _validateReportingManager(
    Employee employee, {
    required bool isUpdate,
  }) async {
    final managerId = employee.reportingManagerId.trim();
    if (managerId.isEmpty) {
      // Unassigned reporting manager is allowed (legacy record or top-level leadership)
      return;
    }

    final empId = employee.employeeId.trim();
    final empUid = employee.employeeUid.trim();

    // 1. Prevent self-reporting (exact code/UID match, never strip prefixes)
    final isSameCode = (empId.isNotEmpty && managerId.toLowerCase() == empId.toLowerCase()) ||
        (empUid.isNotEmpty && managerId.toLowerCase() == empUid.toLowerCase());

    if (isSameCode) {
      throw ArgumentError('An employee cannot report to themselves.');
    }
    if (employee.id != 0 && empId.isEmpty && managerId == employee.id.toString()) {
      throw ArgumentError('An employee cannot report to themselves.');
    }

    // 2. Fetch manager from repository
    final all = await getAllEmployees();
    final manager = all.where((e) {
      final mIdLower = managerId.toLowerCase();
      final isUidMatch = e.employeeUid.isNotEmpty && e.employeeUid.trim().toLowerCase() == mIdLower;
      final isCodeMatch = e.employeeId.isNotEmpty && e.employeeId.trim().toLowerCase() == mIdLower;
      final isEmailMatch = e.emailAddress.isNotEmpty && e.emailAddress.trim().toLowerCase() == mIdLower;
      final isLegacyIdMatch = e.id != 0 && e.employeeId.isEmpty && e.id.toString() == managerId;

      return isUidMatch || isCodeMatch || isEmailMatch || isLegacyIdMatch;
    }).firstOrNull;

    if (manager == null) {
      // If updating an employee whose managerId was already set and unchanged, allow gracefully
      if (isUpdate) {
        final existingEmp = all
            .where(
              (e) =>
                  (empId.isNotEmpty &&
                      e.employeeId.trim().toLowerCase() ==
                          empId.toLowerCase()) ||
                  (employee.id != 0 && e.id == employee.id),
            )
            .firstOrNull;
        if (existingEmp != null &&
            existingEmp.reportingManagerId.trim().toLowerCase() ==
                managerId.toLowerCase()) {
          return;
        }
      }
      throw ArgumentError(
        'Cannot assign reporting manager "$managerId": manager does not exist.',
      );
    }

    // 3. Cross-organization reporting is allowed if manager has active status / access

    // 4. Validate active status
    final mgrStatus = manager.status.trim().toLowerCase();
    final isInactive =
        mgrStatus == 'inactive' ||
        mgrStatus == 'suspended' ||
        mgrStatus == 'archived' ||
        mgrStatus == 'deleted';

    if (isInactive) {
      // If updating an existing employee without changing managerId, don't lock out record
      if (isUpdate) {
        final existingEmp = all
            .where(
              (e) =>
                  (empId.isNotEmpty &&
                      e.employeeId.trim().toLowerCase() ==
                          empId.toLowerCase()) ||
                  (employee.id != 0 && e.id == employee.id),
            )
            .firstOrNull;
        if (existingEmp != null &&
            existingEmp.reportingManagerId.trim().toLowerCase() ==
                managerId.toLowerCase()) {
          return;
        }
      }
      throw ArgumentError(
        'Cannot assign inactive employee "${manager.fullName}" (${manager.employeeId}) as reporting manager.',
      );
    }
  }

  @override
  Future<Employee?> getEmployeeById(int id) async {
    final inMem = _memoryEmployees.where((e) => e.id == id).firstOrNull;
    if (inMem != null) return inMem;
    if (isInMemory) return null;

    final snapshot = await _employeesRef
        .where('id', isEqualTo: id)
        .limit(1)
        .get();
    if (snapshot.docs.isNotEmpty) {
      return _employeeFromFirestore(
        snapshot.docs.first.data(),
        snapshot.docs.first.id,
      );
    }
    final doc = await _employeesRef.doc(id.toString()).get();
    if (doc.exists && doc.data() != null) {
      return _employeeFromFirestore(doc.data()!, doc.id);
    }
    return null;
  }

  @override
  Future<Employee?> getEmployeeByUid(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return null;

    final inMem = _memoryEmployees.where((e) =>
        (e.employeeUid.isNotEmpty && e.employeeUid == cleanUid) ||
        (e.employeeId.isNotEmpty && e.employeeId.toLowerCase() == cleanUid.toLowerCase())
    ).firstOrNull;
    if (inMem != null) return inMem;
    if (isInMemory) return null;

    // 1. Direct document lookup by docId == cleanUid (O(1))
    final doc = await _employeesRef.doc(cleanUid).get();
    if (doc.exists && doc.data() != null) {
      return _employeeFromFirestore(doc.data()!, doc.id);
    }

    // 2. Query by 'employee_uid' field
    final byUidSnap = await _employeesRef
        .where('employee_uid', isEqualTo: cleanUid)
        .limit(1)
        .get();
    if (byUidSnap.docs.isNotEmpty) {
      final d = byUidSnap.docs.first;
      return _employeeFromFirestore(d.data(), d.id);
    }

    // 3. Query by 'employee_id' field (display code)
    final byCodeSnap = await _employeesRef
        .where('employee_id', isEqualTo: cleanUid)
        .limit(1)
        .get();
    if (byCodeSnap.docs.isNotEmpty) {
      final d = byCodeSnap.docs.first;
      return _employeeFromFirestore(d.data(), d.id);
    }

    return null;
  }

  static final Random _secureRandom = Random.secure();

  static String _generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    return '${hex(bytes[0])}${hex(bytes[1])}${hex(bytes[2])}${hex(bytes[3])}-'
        '${hex(bytes[4])}${hex(bytes[5])}-'
        '${hex(bytes[6])}${hex(bytes[7])}-'
        '${hex(bytes[8])}${hex(bytes[9])}-'
        '${hex(bytes[10])}${hex(bytes[11])}${hex(bytes[12])}${hex(bytes[13])}${hex(bytes[14])}${hex(bytes[15])}';
  }

  @override
  Future<Employee?> getEmployeeByUuid(String uuid) async {
    final cleanUuid = uuid.trim();
    if (cleanUuid.isEmpty) return null;

    final inMem = _memoryEmployees
        .where((e) => e.employeeUuid.isNotEmpty && e.employeeUuid == cleanUuid)
        .firstOrNull;
    if (inMem != null) return inMem;
    if (isInMemory) return null;

    final snap = await _employeesRef
        .where('employee_uuid', isEqualTo: cleanUuid)
        .limit(1)
        .get();
    if (snap.docs.isNotEmpty) {
      final d = snap.docs.first;
      return _employeeFromFirestore(d.data(), d.id);
    }
    return null;
  }

  @override
  Future<Employee> addEmployee(Employee employee) async {
    await _validateReportingManager(employee, isUpdate: false);
    var emp = employee;
    final pendingPassword = employee.temporaryPassword.trim();
    final requestedCode = emp.employeeId.trim().toUpperCase();
    final digits = requestedCode.replaceAll(RegExp(r'\D'), '');
    final numVal = int.tryParse(digits) ?? 0;
    final isTimestampId = numVal >= 10000;
    final needsAutoGenerate = requestedCode.isEmpty ||
        requestedCode.startsWith('CAN-') ||
        requestedCode.startsWith('PENDING_') ||
        requestedCode.startsWith('REG-') ||
        isTimestampId;

    if (emp.status.isEmpty) {
      emp = emp.copyWith(status: 'Active');
    }

    final resolvedUuid = emp.employeeUuid.trim().isNotEmpty
        ? emp.employeeUuid.trim()
        : _generateUuidV4();

    if (isInMemory) {
      final targetPrefix = (!needsAutoGenerate && requestedCode.contains('-'))
          ? requestedCode.split('-').first.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase()
          : 'IGT';

      final existingByCode = !needsAutoGenerate
          ? _memoryEmployees
              .where((e) => e.employeeId.trim().toUpperCase() == requestedCode)
              .firstOrNull
          : null;
      final isCollision = existingByCode != null &&
          existingByCode.emailAddress.trim().toLowerCase() !=
              emp.emailAddress.trim().toLowerCase() &&
          (existingByCode.employeeUuid.isEmpty ||
              existingByCode.employeeUuid != resolvedUuid);

      String finalCode;
      if (!needsAutoGenerate && !isCollision) {
        finalCode = requestedCode;
        final currentLast = _memorySequences[targetPrefix] ??
            _computeInMemoryMaxSequence(targetPrefix);
        if (numVal > currentLast && numVal < 100000) {
          _memorySequences[targetPrefix] = numVal;
        }
      } else {
        int nextNum = (_memorySequences[targetPrefix] ??
                _computeInMemoryMaxSequence(targetPrefix)) +
            1;
        String candidate = '$targetPrefix-${nextNum.toString().padLeft(4, '0')}';
        while (_memoryEmployees.any(
          (e) => e.employeeId.trim().toUpperCase() == candidate,
        )) {
          nextNum++;
          candidate = '$targetPrefix-${nextNum.toString().padLeft(4, '0')}';
        }
        _memorySequences[targetPrefix] = nextNum;
        finalCode = candidate;
      }

      final usedIds = <int>{};
      for (final e in _memoryEmployees) {
        if (e.id > 0 && e.id < 100000) usedIds.add(e.id);
      }
      int assignedId = emp.id != 0 && emp.id < 100000 && !usedIds.contains(emp.id)
          ? emp.id
          : resolveEmployeeIntegerId(finalCode, emp.id != 0 ? emp.id : null);
      if (assignedId <= 0 || assignedId >= 100000 || usedIds.contains(assignedId)) {
        int maxId = 0;
        for (final id in usedIds) {
          if (id > maxId) maxId = id;
        }
        assignedId = maxId + 1;
      }

      final saved = emp.copyWith(
        id: assignedId,
        employeeId: finalCode,
        employeeCode: finalCode,
        employeeUid: emp.employeeUid.isNotEmpty && !needsAutoGenerate && !isCollision
            ? emp.employeeUid
            : finalCode,
        employeeUuid: resolvedUuid,
        organizationId: emp.organizationId.trim(),
        temporaryPassword: '',
        passwordHash: '',
        encryptedPassword: '',
      );
      _memoryEmployees.removeWhere(
        (e) => e.employeeId == saved.employeeId || e.id == assignedId,
      );
      _memoryEmployees.add(saved);
      if (pendingPassword.isNotEmpty && _onSetEmployeePassword != null) {
        await _onSetEmployeePassword(employeeId: finalCode, password: pendingPassword);
      }
      invalidateEmployeeCache();
      return saved;
    }

    final orgInfo = await _resolveOrgInfo(
      orgId: emp.organizationId,
      orgName: emp.organizationName,
    );
    final resolvedOrgId = emp.organizationId.trim().isNotEmpty
        ? emp.organizationId.trim()
        : orgInfo.organizationId;
    final targetPrefix = (!needsAutoGenerate && requestedCode.contains('-'))
        ? requestedCode.split('-').first.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase()
        : orgInfo.prefix;

    final fallbackSeedMax = await _computeMaxSequenceForPrefix(targetPrefix);
    final assignedId = await _resolveUniqueSequenceId(
      docId: needsAutoGenerate ? targetPrefix : requestedCode,
      requestedId: emp.id != 0 ? emp.id : null,
    );

    final rawImage = emp.profileImageUrl.trim();
    final hasDeferredUpload =
        rawImage.isNotEmpty &&
        !rawImage.startsWith('http://') &&
        !rawImage.startsWith('https://');
    final empForTx = emp.copyWith(
      id: assignedId,
      employeeUuid: resolvedUuid,
      organizationId: resolvedOrgId,
      profileImageUrl: hasDeferredUpload ? '' : rawImage,
      temporaryPassword: '',
      passwordHash: '',
      encryptedPassword: '',
    );

    final savedWithoutPhoto = await _firestore.runTransaction<Employee>((transaction) async {
      final seqRef = _sequencesRef.doc(targetPrefix);
      final seqSnap = await transaction.get(seqRef);
      int currentLast = (seqSnap.data()?['last_number'] as num?)?.toInt() ?? 0;
      if (currentLast < fallbackSeedMax) {
        currentLast = fallbackSeedMax;
      }

      bool useRequestedCode = false;
      if (!needsAutoGenerate && requestedCode.isNotEmpty) {
        final reqSnap = await transaction.get(_employeesRef.doc(requestedCode));
        if (!reqSnap.exists) {
          useRequestedCode = true;
        } else {
          final existingData = reqSnap.data() ?? const <String, dynamic>{};
          final existingEmail =
              (existingData['email_address'] as String? ?? '').trim().toLowerCase();
          final existingUuid =
              (existingData['employee_uuid'] as String? ?? '').trim();
          final samePerson = (existingUuid.isNotEmpty && existingUuid == resolvedUuid) ||
              (existingEmail.isNotEmpty &&
                  existingEmail == empForTx.emailAddress.trim().toLowerCase());
          useRequestedCode = samePerson;
        }
      }

      late String finalCode;
      late int nextLastNumber;

      if (useRequestedCode) {
        finalCode = requestedCode;
        final isSamePrefix = requestedCode.startsWith('$targetPrefix-');
        nextLastNumber = (isSamePrefix && numVal > currentLast && numVal < 100000)
            ? numVal
            : currentLast;
      } else {
        int candidateNum = currentLast + 1;
        String candidateCode = '$targetPrefix-${candidateNum.toString().padLeft(4, '0')}';
        for (int guard = 0; guard < 25; guard++) {
          final existingSnap = await transaction.get(_employeesRef.doc(candidateCode));
          if (!existingSnap.exists) break;
          candidateNum++;
          candidateCode = '$targetPrefix-${candidateNum.toString().padLeft(4, '0')}';
        }
        finalCode = candidateCode;
        nextLastNumber = candidateNum;
      }

      final finalizedEmp = empForTx.copyWith(
        employeeId: finalCode,
        employeeCode: finalCode,
        employeeUid: (empForTx.employeeUid.isNotEmpty && useRequestedCode)
            ? empForTx.employeeUid
            : finalCode,
      );

      final seqPayload = <String, dynamic>{
        'prefix': targetPrefix,
        'last_number': nextLastNumber,
        'updated_at': FieldValue.serverTimestamp(),
      };
      if (resolvedOrgId.isNotEmpty) {
        seqPayload['organization_ids'] = FieldValue.arrayUnion([resolvedOrgId]);
      }
      transaction.set(seqRef, seqPayload, SetOptions(merge: true));

      final empData = _employeeToFirestore(finalizedEmp);
      empData['created_at'] = FieldValue.serverTimestamp();
      transaction.set(_employeesRef.doc(finalCode), empData, SetOptions(merge: true));

      return finalizedEmp;
    });

    var saved = savedWithoutPhoto;
    if (hasDeferredUpload) {
      final storageUrl = await _uploadEmployeePhotoToStorage(
        saved.employeeId,
        rawImage,
      );
      if (storageUrl.isNotEmpty) {
        saved = saved.copyWith(profileImageUrl: storageUrl);
        await _employeesRef.doc(saved.employeeId).set({
          'profile_image_url': storageUrl,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
    }

    if (pendingPassword.isNotEmpty) {
      final savedOnServer = _onSetEmployeePassword != null &&
          await _onSetEmployeePassword(
            employeeId: saved.employeeId,
            password: pendingPassword,
          );
      if (!savedOnServer) {
        throw StateError(
          'Employee created, but failed to save password securely on the server. Please verify Admin session and set the password again.',
        );
      }
    }

    _memoryEmployees.removeWhere(
      (e) => e.employeeId == saved.employeeId || e.id == assignedId,
    );
    _memoryEmployees.add(saved);
    invalidateEmployeeCache();
    return saved;
  }

  @override
  Future<String> getNextEmployeeId({String? prefix}) async {
    return _generateNextEmployeeId(prefix: prefix);
  }

  @override
  Future<void> updateEmployee(Employee employee) async {
    await _validateReportingManager(employee, isUpdate: true);
    final pendingPassword = employee.temporaryPassword.trim();
    var emp = employee.copyWith(
      temporaryPassword: '',
      passwordHash: '',
      encryptedPassword: '',
    );
    String docId = emp.employeeId.isNotEmpty
        ? emp.employeeId
        : (emp.id != 0 ? emp.id.toString() : '');

    if (isInMemory) {
      if (docId.isEmpty) {
        final newEmpId = await _generateNextEmployeeId();
        docId = newEmpId;
        emp = emp.copyWith(employeeId: newEmpId);
      }
      final idx = _memoryEmployees.indexWhere(
        (e) =>
            (e.employeeId.isNotEmpty && e.employeeId == emp.employeeId) ||
            (emp.id != 0 && e.id == emp.id),
      );
      if (idx != -1) {
        _memoryEmployees[idx] = emp;
      } else {
        _memoryEmployees.add(emp);
      }
      if (pendingPassword.isNotEmpty && _onSetEmployeePassword != null) {
        await _onSetEmployeePassword(employeeId: docId, password: pendingPassword);
      }
      invalidateEmployeeCache();
      return;
    }

    if (docId.isEmpty) {
      final snapshot = await _employeesRef
          .where('id', isEqualTo: emp.id)
          .limit(1)
          .get();
      if (snapshot.docs.isNotEmpty) {
        docId = snapshot.docs.first.id;
      } else {
        final orgPrefix = await _resolveOrgPrefix(emp.organizationName);
        final newEmpId = await _generateNextEmployeeId(prefix: orgPrefix);
        docId = newEmpId;
        emp = emp.copyWith(employeeId: newEmpId);
      }
    }

    if (emp.profileImageUrl.isNotEmpty) {
      final storageUrl = await _uploadEmployeePhotoToStorage(
        docId,
        emp.profileImageUrl,
      );
      emp = emp.copyWith(profileImageUrl: storageUrl);
    }

    final existingUid = emp.employeeUid.isNotEmpty ? emp.employeeUid : docId;
    var existingUuid = emp.employeeUuid.trim();
    var resolvedOrgId = emp.organizationId.trim();
    if (existingUuid.isEmpty || resolvedOrgId.isEmpty) {
      try {
        final existingDoc = await _employeesRef.doc(docId).get();
        final existingData = existingDoc.data();
        if (existingData != null) {
          if (existingUuid.isEmpty) {
            existingUuid =
                (existingData['employee_uuid'] as String? ?? '').trim();
          }
          if (resolvedOrgId.isEmpty) {
            resolvedOrgId =
                (existingData['organization_id'] as String? ?? '').trim();
          }
        }
      } catch (_) {}
    }
    if (existingUuid.isEmpty) {
      existingUuid = _generateUuidV4();
    }
    if (resolvedOrgId.isEmpty) {
      resolvedOrgId = await _resolveOrgId(emp.organizationName);
    }
    final resolvedCode =
        emp.employeeCode.trim().isNotEmpty ? emp.employeeCode.trim() : docId;
    emp = emp.copyWith(
      employeeUid: existingUid,
      employeeUuid: existingUuid,
      employeeCode: resolvedCode,
      organizationId: resolvedOrgId,
    );

    final data = _employeeToFirestore(emp);
    await _employeesRef.doc(docId).set(data, SetOptions(merge: true));
    if (pendingPassword.isNotEmpty) {
      final savedOnServer = _onSetEmployeePassword != null &&
          await _onSetEmployeePassword(
            employeeId: docId,
            password: pendingPassword,
          );
      if (!savedOnServer) {
        throw StateError(
          'Employee profile updated, but failed to update password securely on the server. Please verify Admin session and retry.',
        );
      }
    }
    final idx = _memoryEmployees.indexWhere(
      (e) =>
          (e.employeeId.isNotEmpty && e.employeeId == emp.employeeId) ||
          (emp.id != 0 && e.id == emp.id),
    );
    if (idx != -1) {
      _memoryEmployees[idx] = emp;
    } else {
      _memoryEmployees.add(emp);
    }
    invalidateEmployeeCache();
  }

  @override
  Future<void> updateBulkLeavePolicy({
    required List<int> employeeIds,
    required String leaveType,
    required double allowedLeaves,
    required String leaveAllocationFrequency,
    required bool requiresLeaveApproval,
    String? effectiveDate,
  }) async {
    final batch = _firestore.batch();
    final snapshot = await _employeesRef.get();
    final idSet = employeeIds.toSet();

    for (final doc in snapshot.docs) {
      final data = doc.data();
      final assignedId = resolveEmployeeIntegerId(doc.id, data['id'] as int?);
      final empId = assignedId;

      if (idSet.contains(empId)) {
        final updateData = <String, dynamic>{
          'leave_type': leaveType,
          'allowed_leaves': allowedLeaves,
          'leave_allocation_frequency': leaveAllocationFrequency,
          'requires_leave_approval': requiresLeaveApproval,
          'effective_date': effectiveDate ?? '',
          'updated_at': FieldValue.serverTimestamp(),
        };
        batch.set(doc.reference, updateData, SetOptions(merge: true));
      }
    }
    await batch.commit();
    invalidateEmployeeCache();
  }

  @override
  Future<void> deleteEmployee(int id, {String? employeeUid, String? employeeCode}) async {
    _memoryEmployees.removeWhere((e) =>
        (employeeUid != null && employeeUid.isNotEmpty && e.employeeUid == employeeUid) ||
        (employeeCode != null && employeeCode.isNotEmpty && e.employeeId == employeeCode) ||
        (e.id == id && (employeeUid == null || employeeUid.isEmpty) && (employeeCode == null || employeeCode.isEmpty)));
    invalidateEmployeeCache();
    if (isInMemory) return;

    // 1. Primary: Targeted deletion by immutable employeeUid
    if (employeeUid != null && employeeUid.trim().isNotEmpty) {
      final cleanUid = employeeUid.trim();
      final directDoc = await _employeesRef.doc(cleanUid).get();
      if (directDoc.exists) {
        await directDoc.reference.delete();
        return;
      }
      final uidSnap = await _employeesRef.where('employee_uid', isEqualTo: cleanUid).get();
      for (final doc in uidSnap.docs) {
        await doc.reference.delete();
      }
      if (uidSnap.docs.isNotEmpty) return;
    }

    // 2. Secondary: Targeted deletion by exact employeeCode (e.g. "INGT-0002")
    if (employeeCode != null && employeeCode.trim().isNotEmpty) {
      final cleanCode = employeeCode.trim();
      final directDoc = await _employeesRef.doc(cleanCode).get();
      if (directDoc.exists) {
        await directDoc.reference.delete();
        return;
      }
      final codeSnap = await _employeesRef.where('employee_id', isEqualTo: cleanCode).get();
      for (final doc in codeSnap.docs) {
        await doc.reference.delete();
      }
      if (codeSnap.docs.isNotEmpty) return;
    }

    // 3. Fallback: by stored integer 'id' field if neither UID nor code was provided
    if (id > 0) {
      final snapshot = await _employeesRef
          .where('id', isEqualTo: id)
          .get();
      if (snapshot.docs.length == 1) {
        await snapshot.docs.first.reference.delete();
        return;
      }
      final doc = await _employeesRef.doc(id.toString()).get();
      if (doc.exists) {
        await doc.reference.delete();
        return;
      }
    }
  }

  @override
  Future<EmployeePhotoAsset> uploadEmployeeProfileImage({
    required String employeeId,
    required String role,
    required Uint8List imageBytes,
    required String fileName,
    required String mimeType,
  }) async {
    final folder = _folderForEmployee(employeeId, role);
    final storagePath = 'Employee Photo/$folder/$fileName';
    try {
      final ref = _storage.ref().child(storagePath);
      final uploadTask = await ref.putData(
        imageBytes,
        SettableMetadata(contentType: mimeType),
      );
      final downloadUrl = await uploadTask.ref.getDownloadURL();
      return EmployeePhotoAsset(
        url: downloadUrl,
        publicId: storagePath,
        folder: folder,
      );
    } catch (_) {}

    // Fallback to local base64 Data URI if network or backend upload service is unreachable
    final base64Str = base64Encode(imageBytes);
    final dataUri = 'data:$mimeType;base64,$base64Str';
    return EmployeePhotoAsset(
      url: dataUri,
      publicId: 'local_${DateTime.now().millisecondsSinceEpoch}',
      folder: folder,
    );
  }

  @override
  Future<RegistrationLink> createRegistrationLink({
    required String generatedBy,
    String? organizationName,
    String? department,
    String? designation,
    bool isExperienceMandatory = false,
    String? referredBy,
    String? referredByMobile,
    String? referredByEmployeeId,
  }) async {
    final docRef = _registrationLinksRef.doc();
    final linkId = 'lnk_${docRef.id.substring(0, 8)}';
    final now = DateTime.now();
    final expiry = now.add(const Duration(days: 7));

    final link = RegistrationLink(
      id: now.millisecondsSinceEpoch ~/ 1000,
      linkId: linkId,
      generatedBy: generatedBy,
      generatedDate: now.toIso8601String(),
      expiryDate: expiry.toIso8601String(),
      linkStatus: 'Pending',
      organizationName: organizationName ?? '',
      department: department ?? '',
      designation: designation ?? '',
      isExperienceMandatory: isExperienceMandatory,
      referredBy: referredBy ?? '',
      referredByMobile: referredByMobile ?? '',
      referredByEmployeeId: referredByEmployeeId ?? '',
    );

    final data = link.toMap();
    data['created_at'] = FieldValue.serverTimestamp();
    data['updated_at'] = FieldValue.serverTimestamp();

    await _registrationLinksRef.doc(linkId).set(data);
    return link;
  }

  static const Employee superAdminMotherAccount = _superAdminMotherAccount;

  static const Employee _superAdminMotherAccount = Employee(
    id: 1,
    employeeId: 'EMP-0001',
    employeeUid: 'EMP-0001',
    firstName: 'Super',
    lastName: 'Admin',
    emailAddress: 'admin@company.com',
    phoneNumber: '+91 9876543210',
    gender: 'Male',
    dob: '1990-01-01',
    organizationName: 'IGREEN TECHNOLOGIES',
    department: 'Management',
    designation: 'Super Administrator',
    employmentType: 'Full-time',
    joiningDate: '2024-01-01',
    userType: 'Super Admin',
    status: 'Active',
    accessPermissions: Employee.allSidebarPermissions,
  );

  @override
  Future<List<Employee>> getAllEmployees({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedEmployees != null && _cachedEmployeesTimestamp != null) {
      if (DateTime.now().difference(_cachedEmployeesTimestamp!) < _memoryCacheDuration) {
        return List.unmodifiable(_cachedEmployees!);
      }
    }

    if (isInMemory) {
      _memoryEmployees.removeWhere((e) =>
          e.employeeId == 'EMP-1001' ||
          e.emailAddress.toLowerCase() == 'rahul.sharma@igreen.com');
      final list = List<Employee>.from(_memoryEmployees);
      list.sort((a, b) {
        final numA = int.tryParse(a.employeeId.replaceAll(RegExp(r'[^0-9]'), '')) ?? a.id;
        final numB = int.tryParse(b.employeeId.replaceAll(RegExp(r'[^0-9]'), '')) ?? b.id;
        if (numA != numB) return numA.compareTo(numB);
        return a.employeeId.compareTo(b.employeeId);
      });
      _cachedEmployees = List.unmodifiable(list);
      _cachedEmployeesTimestamp = DateTime.now();
      return List.unmodifiable(list);
    }
    final result = <Employee>[];
    final seenKeys = <String>{};

    try {
      final snapshot = await _safeGetQuery(_employeesRef);
      final rawList = <Employee>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final email = ((data['email_address'] ?? data['emailAddress']) as String? ?? '').toLowerCase();
        final docCode = ((data['employee_id'] ?? data['employeeId']) as String? ?? doc.id);
        // Clean out legacy Rahul Sharma dummy employee if found in Firestore
        if (email == 'rahul.sharma@igreen.com' || docCode == 'EMP-1001') {
          doc.reference.delete().ignore();
          continue;
        }

        final emp = _employeeFromFirestore(doc.data(), doc.id);
        rawList.add(emp);
      }

      // Identify which employees have a valid organization dynamic prefix (e.g. IGT-)
      final hasDynamicPrefix = <String>{};
      for (final emp in rawList) {
        if (!emp.employeeId.startsWith('EMP-') && !emp.employeeId.startsWith('CAN-')) {
          if (emp.emailAddress.trim().isNotEmpty) {
            hasDynamicPrefix.add(emp.emailAddress.trim().toLowerCase());
          }
          if (emp.id > 0) {
            hasDynamicPrefix.add('id_${emp.id}');
          }
        }
      }

      for (final emp in rawList) {
        final empIdUpper = emp.employeeId.trim().toUpperCase();
        if (empIdUpper.startsWith('CAN-') || empIdUpper.startsWith('PENDING_')) {
          continue;
        }
        final emailKey = emp.emailAddress.trim().toLowerCase();
        final idKey = 'id_${emp.id}';
        final isDuplicateEmpDoc = emp.employeeId.startsWith('EMP-') &&
            ((emailKey.isNotEmpty && hasDynamicPrefix.contains(emailKey)) ||
             (emp.id > 0 && hasDynamicPrefix.contains(idKey)));

        if (isDuplicateEmpDoc) {
          // Stale duplicate document created during legacy bug — purge from DB and omit from UI
          _employeesRef.doc(emp.employeeId).delete().ignore();
          continue;
        }

        final key = emp.employeeId.isNotEmpty
            ? emp.employeeId
            : (emp.id != 0 ? emp.id.toString() : emailKey);
        if (seenKeys.add(key)) {
          result.add(emp);
        }
      }

      // Ensure at least one Super Admin account exists in Firestore if database is completely empty
      final hasSuperAdmin = result.any((e) => e.isSuperAdmin);
      if (!hasSuperAdmin && result.isEmpty) {
        final prefix = await _resolveOrgPrefix();
        final mother = _superAdminMotherAccount.copyWith(employeeId: '$prefix-0001');
        final data = _employeeToFirestore(mother);
        data['created_at'] = FieldValue.serverTimestamp();
        await _employeesRef.doc('$prefix-0001').set(data, SetOptions(merge: true));
        result.insert(0, mother);
      }

      // Sort all employees sequentially by ID number (Option A: EMP-0001, EMP-0002, ...)
      result.sort((a, b) {
        final numA = int.tryParse(a.employeeId.replaceAll(RegExp(r'[^0-9]'), '')) ?? a.id;
        final numB = int.tryParse(b.employeeId.replaceAll(RegExp(r'[^0-9]'), '')) ?? b.id;
        if (numA != numB) return numA.compareTo(numB);
        return a.employeeId.compareTo(b.employeeId);
      });

      _memoryEmployees.clear();
      _memoryEmployees.addAll(result);
      _cachedEmployees = List.unmodifiable(result);
      _cachedEmployeesTimestamp = DateTime.now();
    } catch (e) {
      debugPrint('Firebase getAllEmployees error: $e');
      if (result.isEmpty && _cachedEmployees != null && _cachedEmployees!.isNotEmpty) {
        return List.unmodifiable(_cachedEmployees!);
      }
      if (result.isEmpty && _memoryEmployees.isNotEmpty) {
        return List.unmodifiable(_memoryEmployees);
      }
      if (result.isEmpty) {
        result.add(_superAdminMotherAccount);
      }
    }

    return result;
  }

  bool _shouldPreferCandidateResponse(
    CandidateResponse candidate,
    CandidateResponse? existing,
  ) {
    if (existing == null) return true;
    final candIsDraft = candidate.status.trim().toLowerCase() == 'draft';
    final existIsDraft = existing.status.trim().toLowerCase() == 'draft';
    if (existIsDraft && !candIsDraft) return true;
    if (!existIsDraft && candIsDraft) return false;
    return candidate.submittedDate.compareTo(existing.submittedDate) >= 0;
  }

  Map<String, dynamic> _mergeCandidateIntoLinkData(
    Map<String, dynamic> data,
    CandidateResponse cand,
  ) {
    final updated = Map<String, dynamic>.from(data);
    if (cand.employeeData.fullName.trim().isNotEmpty &&
        ((updated['employee_name']?.toString() ?? '').trim().isEmpty ||
            updated['employee_name'] == '-')) {
      updated['employee_name'] = cand.employeeData.fullName;
    }
    if (cand.candidateId.isNotEmpty &&
        ((updated['employee_id']?.toString() ?? '').trim().isEmpty ||
            updated['employee_id'] == '-')) {
      updated['employee_id'] = cand.candidateId;
    }
    final candStatusLower = cand.status.trim().toLowerCase();
    if (cand.status.isNotEmpty &&
        candStatusLower != 'pending' &&
        candStatusLower != 'draft') {
      updated['link_status'] = cand.status;
      updated['status'] = cand.status;
    }
    if ((updated['submitted_date']?.toString() ?? '').trim().isEmpty &&
        cand.submittedDate.isNotEmpty) {
      updated['submitted_date'] = cand.submittedDate;
    }
    if ((updated['submitted_by']?.toString() ?? '').trim().isEmpty &&
        cand.employeeData.fullName.trim().isNotEmpty) {
      updated['submitted_by'] = cand.employeeData.fullName;
    }
    return updated;
  }

  @override
  Future<List<RegistrationLink>> getRegistrationLinks() async {
    final links = <RegistrationLink>[];

    try {
      final snapshot = await _registrationLinksRef.get();
      final candSnapshot = await _candidateResponsesRef.get();

      final candByLinkId = <String, CandidateResponse>{};
      final candByCandId = <String, CandidateResponse>{};
      for (final doc in candSnapshot.docs) {
        try {
          final resp = CandidateResponse.fromMap(doc.data());
          if (resp.linkId.isNotEmpty &&
              _shouldPreferCandidateResponse(resp, candByLinkId[resp.linkId])) {
            candByLinkId[resp.linkId] = resp;
          }
          if (resp.candidateId.isNotEmpty &&
              _shouldPreferCandidateResponse(
                resp,
                candByCandId[resp.candidateId],
              )) {
            candByCandId[resp.candidateId] = resp;
          }
          if (_shouldPreferCandidateResponse(resp, candByCandId[doc.id])) {
            candByCandId[doc.id] = resp;
          }
        } catch (_) {}
      }

      final now = DateTime.now();

      for (final doc in snapshot.docs) {
        try {
          var data = Map<String, dynamic>.from(doc.data());
          final linkId = (data['link_id']?.toString() ?? doc.id).trim();
          data['link_id'] = linkId.isNotEmpty ? linkId : doc.id;
          final empId = (data['employee_id']?.toString() ?? '').trim();

          final cand =
              candByLinkId[linkId] ??
              candByLinkId[doc.id] ??
              (empId.isNotEmpty ? candByCandId[empId] : null) ??
              candByCandId[linkId];

          if (cand != null) {
            data = _mergeCandidateIntoLinkData(data, cand);
          }

          var link = RegistrationLink.fromMap(data);
          final statusLower = link.linkStatus.trim().toLowerCase();

          // Mark pending links as Expired instead of deleting them on read
          if (statusLower == 'pending' && link.expiryDate.isNotEmpty) {
            final expiry = DateTime.tryParse(link.expiryDate);
            if (expiry != null && now.isAfter(expiry)) {
              link = link.copyWith(linkStatus: 'Expired');
            }
          }

          links.add(link);
        } catch (_) {}
      }

      for (final doc in candSnapshot.docs) {
        try {
          final cand = CandidateResponse.fromMap(doc.data());
          final s = cand.status.trim().toLowerCase();
          if (s != 'converted' && s != 'registered') {
            final exists = links.any(
              (l) =>
                  (cand.linkId.isNotEmpty && l.linkId == cand.linkId) ||
                  (cand.candidateId.isNotEmpty &&
                      (l.employeeId == cand.candidateId ||
                          l.linkId == cand.candidateId)),
            );
            if (!exists) {
              links.add(
                RegistrationLink(
                  id: cand.id,
                  linkId: cand.linkId.isNotEmpty
                      ? cand.linkId
                      : cand.candidateId,
                  generatedBy: 'Candidate',
                  generatedDate: cand.submittedDate,
                  expiryDate: '',
                  linkStatus: cand.status,
                  employeeName: cand.employeeData.fullName,
                  employeeId: cand.candidateId,
                  organizationName: cand.employeeData.organizationName,
                  department: cand.employeeData.department,
                  designation: cand.employeeData.designation,
                  submittedDate: cand.submittedDate,
                  submittedBy: cand.employeeData.fullName,
                ),
              );
            }
          }
        } catch (_) {}
      }
    } catch (e, st) {
      debugPrint('Firebase getRegistrationLinks error: $e\n$st');
    }

    return links;
  }

  @override
  Stream<List<RegistrationLink>> watchRegistrationLinks() {
    if (isInMemory) {
      return Stream.fromFuture(getRegistrationLinks());
    }
    late final StreamController<List<RegistrationLink>> controller;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? linksSub;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? candSub;
    var isFetching = false;
    var needsRefetch = false;

    Future<void> emitLatest() async {
      if (isFetching) {
        needsRefetch = true;
        return;
      }
      isFetching = true;
      try {
        do {
          needsRefetch = false;
          final data = await getRegistrationLinks();
          if (!controller.isClosed) {
            controller.add(data);
          }
        } while (needsRefetch && !controller.isClosed);
      } catch (e, st) {
        if (!controller.isClosed) {
          controller.addError(e, st);
        }
      } finally {
        isFetching = false;
      }
    }

    controller = StreamController<List<RegistrationLink>>.broadcast(
      onListen: () {
        linksSub = _registrationLinksRef.snapshots().listen(
          (_) => emitLatest(),
          onError: (Object e, StackTrace st) {
            if (!controller.isClosed) controller.addError(e, st);
          },
        );
        candSub = _candidateResponsesRef.snapshots().listen(
          (_) => emitLatest(),
          onError: (_) {},
        );
      },
      onCancel: () async {
        await linksSub?.cancel();
        await candSub?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<RegistrationLink?> getRegistrationLinkById(String linkId) async {
    try {
      Map<String, dynamic>? linkData;
      final doc = await _safeGetDoc(_registrationLinksRef.doc(linkId));
      if (doc.exists && doc.data() != null) {
        linkData = Map<String, dynamic>.from(doc.data()!);
        linkData['link_id'] =
            (linkData['link_id']?.toString() ?? '').trim().isNotEmpty
            ? linkData['link_id']
            : doc.id;
      } else {
        final query = await _safeGetQuery(
          _registrationLinksRef
              .where('link_id', isEqualTo: linkId)
              .limit(1),
        );
        if (query.docs.isNotEmpty) {
          linkData = Map<String, dynamic>.from(query.docs.first.data());
          linkData['link_id'] =
              (linkData['link_id']?.toString() ?? '').trim().isNotEmpty
              ? linkData['link_id']
              : query.docs.first.id;
        }
      }

      if (linkData != null) {
        final empId = (linkData['employee_id']?.toString() ?? '').trim();
        final cand =
            await getCandidateResponseByLinkId(linkId) ??
            (empId.isNotEmpty
                ? await getCandidateResponseByCandidateId(empId)
                : null);
        if (cand != null) {
          linkData = _mergeCandidateIntoLinkData(linkData, cand);
        }

        var link = RegistrationLink.fromMap(linkData);
        if (link.linkStatus.trim().toLowerCase() == 'pending' &&
            link.expiryDate.isNotEmpty) {
          final expiry = DateTime.tryParse(link.expiryDate);
          if (expiry != null && DateTime.now().isAfter(expiry)) {
            link = link.copyWith(linkStatus: 'Expired');
          }
        }
        return link;
      }

      final candResp =
          await getCandidateResponseByLinkId(linkId) ??
          await getCandidateResponseByCandidateId(linkId);
      if (candResp != null) {
        return RegistrationLink(
          id: candResp.id,
          linkId: candResp.linkId.isNotEmpty
              ? candResp.linkId
              : candResp.candidateId,
          generatedBy: 'Candidate',
          generatedDate: candResp.submittedDate,
          expiryDate: '',
          linkStatus: candResp.status,
          employeeName: candResp.employeeData.fullName,
          employeeId: candResp.candidateId,
          organizationName: candResp.employeeData.organizationName,
          department: candResp.employeeData.department,
          designation: candResp.employeeData.designation,
          submittedDate: candResp.submittedDate,
          submittedBy: candResp.employeeData.fullName,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> updateRegistrationLinkStatus({
    required String linkId,
    required String linkStatus,
    String? candidateId,
  }) async {
    if (isInMemory) return;
    try {
      final batch = _firestore.batch();
      if (linkId.isNotEmpty) {
        batch.set(_registrationLinksRef.doc(linkId), {
          'link_status': linkStatus,
          'status': linkStatus,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      if (candidateId != null && candidateId.isNotEmpty) {
        batch.set(_candidateResponsesRef.doc(candidateId), {
          'status': linkStatus,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }

      // Also batch update any candidate_responses matching linkId
      if (linkId.isNotEmpty) {
        final candByLink = await _candidateResponsesRef
            .where('link_id', isEqualTo: linkId)
            .get();
        for (final doc in candByLink.docs) {
          batch.set(doc.reference, {
            'status': linkStatus,
            'updated_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      }

      // Also batch update any candidate_responses or registration_links matching candidateId
      if (candidateId != null && candidateId.isNotEmpty) {
        final candById = await _candidateResponsesRef
            .where('candidate_id', isEqualTo: candidateId)
            .get();
        for (final doc in candById.docs) {
          batch.set(doc.reference, {
            'status': linkStatus,
            'updated_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }

        final linksByCand = await _registrationLinksRef
            .where('employee_id', isEqualTo: candidateId)
            .get();
        for (final doc in linksByCand.docs) {
          batch.set(doc.reference, {
            'link_status': linkStatus,
            'status': linkStatus,
            'updated_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      }

      await batch.commit();

      final query = await _registrationLinksRef
          .where('link_id', isEqualTo: linkId)
          .get();
      for (final doc in query.docs) {
        await doc.reference.set({
          'link_status': linkStatus,
          'status': linkStatus,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
    } catch (e) {
      debugPrint('updateRegistrationLinkStatus error: $e');
    }
  }

  @override
  Future<Employee> submitEmployeeRegistration({
    required String linkId,
    required Employee employeeData,
    bool isSubmit = true,
  }) async {
    final batch = _firestore.batch();
    final nowIso = DateTime.now().toIso8601String();

    DocumentSnapshot<Map<String, dynamic>>? linkDoc =
        await _safeGetDoc(_registrationLinksRef.doc(linkId));
    if (!linkDoc.exists || linkDoc.data() == null) {
      final query = await _safeGetQuery(
        _registrationLinksRef
            .where('link_id', isEqualTo: linkId)
            .limit(1),
      );
      if (query.docs.isNotEmpty) {
        linkDoc = query.docs.first;
      }
    }

    final existingStatus = (linkDoc.exists && linkDoc.data() != null)
        ? (linkDoc.data()!['link_status'] as String? ?? 'Pending')
        : 'Pending';
    final currentStatus = existingStatus.trim().toLowerCase();
    if (currentStatus == 'converted' || currentStatus == 'registered') {
      throw Exception(
        'This candidate link has already been converted into an employee.',
      );
    }
    if (isSubmit && currentStatus == 'accepted') {
      throw Exception(
        'This candidate response has already been accepted and cannot be modified here.',
      );
    }

    final existingLinkCandId = (linkDoc.exists && linkDoc.data() != null)
        ? (linkDoc.data()!['employee_id'] as String? ?? '')
        : '';
    final existingResp = await getCandidateResponseByLinkId(linkId);

    String candidateId = employeeData.employeeId;
    if (candidateId.isEmpty ||
        candidateId.startsWith('pending_') ||
        !candidateId.startsWith('CAN-')) {
      if (existingLinkCandId.isNotEmpty &&
          existingLinkCandId.startsWith('CAN-')) {
        candidateId = existingLinkCandId;
      } else if (existingResp != null &&
          existingResp.candidateId.isNotEmpty &&
          existingResp.candidateId.startsWith('CAN-')) {
        candidateId = existingResp.candidateId;
      } else {
        candidateId = await _generateNextCandidateId();
      }
    }

    final existingRespStatusLower =
        (existingResp?.status ?? '').trim().toLowerCase();
    final nextStatus = isSubmit
        ? (currentStatus == 'correction requested' ||
                  currentStatus == 'correction_requested'
              ? 'Resubmitted'
              : 'Submitted')
        : ((existingRespStatusLower == 'submitted' ||
                  existingRespStatusLower == 'resubmitted' ||
                  existingRespStatusLower == 'correction requested' ||
                  existingRespStatusLower == 'correction_requested')
              ? existingResp!.status
              : 'Draft');

    var finalEmployee = employeeData.copyWith(
      employeeId: candidateId,
      status: nextStatus,
    );

    if (finalEmployee.profileImageUrl.isNotEmpty) {
      final storageUrl = await _uploadEmployeePhotoToStorage(
        candidateId,
        finalEmployee.profileImageUrl,
      );
      finalEmployee = finalEmployee.copyWith(profileImageUrl: storageUrl);
    }

    final targetDocId = linkDoc.exists ? linkDoc.id : linkId;
    final linkRef = _registrationLinksRef.doc(targetDocId);
    final nextLinkStatus = isSubmit
        ? nextStatus
        : (existingStatus.isEmpty ? 'Pending' : existingStatus);

    final linkPayload = <String, dynamic>{
      'link_id': linkId,
      'link_status': nextLinkStatus,
      'status': nextLinkStatus,
      'submitted_date': isSubmit
          ? nowIso
          : (linkDoc.exists && linkDoc.data() != null
                ? (linkDoc.data()!['submitted_date'] ?? '')
                : ''),
      'submitted_by': isSubmit
          ? finalEmployee.fullName
          : (linkDoc.exists && linkDoc.data() != null
                ? (linkDoc.data()!['submitted_by'] ?? '')
                : ''),
      'employee_name': finalEmployee.fullName,
      'employee_id': candidateId,
      if (finalEmployee.organizationId.isNotEmpty)
        'organization_id': finalEmployee.organizationId,
      if (finalEmployee.organizationName.isNotEmpty)
        'organization_name': finalEmployee.organizationName,
      if (finalEmployee.department.isNotEmpty)
        'department': finalEmployee.department,
      if (finalEmployee.designation.isNotEmpty)
        'designation': finalEmployee.designation,
      'updated_at': FieldValue.serverTimestamp(),
    };
    batch.set(linkRef, linkPayload, SetOptions(merge: true));

    final candidateResponse = CandidateResponse(
      candidateId: candidateId,
      linkId: linkId,
      organizationId: finalEmployee.organizationId,
      employeeData: finalEmployee,
      submittedDate: isSubmit ? nowIso : (existingResp?.submittedDate ?? ''),
      status: nextStatus,
    );

    batch.set(
      _candidateResponsesRef.doc(candidateId),
      candidateResponse.toMap(),
      SetOptions(merge: true),
    );

    await _safeCommitBatch(batch);
    return finalEmployee;
  }

  @override
  Future<CandidateResponse?> getCandidateResponseByLinkId(String linkId) async {
    try {
      final query = await _candidateResponsesRef
          .where('link_id', isEqualTo: linkId)
          .limit(1)
          .get();
      if (query.docs.isNotEmpty) {
        return CandidateResponse.fromMap(query.docs.first.data());
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<CandidateResponse?> getCandidateResponseByCandidateId(
    String candidateId,
  ) async {
    try {
      final doc = await _candidateResponsesRef.doc(candidateId).get();
      if (doc.exists && doc.data() != null) {
        return CandidateResponse.fromMap(doc.data()!);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<CandidateResponse>> getCandidateResponses() async {
    try {
      final snapshot = await _candidateResponsesRef.get();
      return snapshot.docs
          .map((doc) => CandidateResponse.fromMap(doc.data()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Stream<List<CandidateResponse>> watchCandidateResponses() {
    if (isInMemory) {
      return Stream.fromFuture(getCandidateResponses());
    }
    return _candidateResponsesRef.snapshots().map((snapshot) {
      final list = <CandidateResponse>[];
      for (final doc in snapshot.docs) {
        try {
          list.add(CandidateResponse.fromMap(doc.data()));
        } catch (_) {}
      }
      return list;
    });
  }

  @override
  Future<String> createCorrectionRequest({
    required String candidateId,
    required String linkId,
    required String candidateResponseId,
    required String remarks,
    required String requestedBy,
    bool allowEditing = true,
    Duration validity = const Duration(days: 7),
  }) async {
    final batch = _firestore.batch();

    // Invalidate / expire any existing active correction requests for this candidate/link
    try {
      final existingActive = await _correctionRequestsRef
          .where('candidate_id', isEqualTo: candidateId)
          .where('status', isEqualTo: 'active')
          .get();
      for (final doc in existingActive.docs) {
        batch.update(doc.reference, {
          'status': 'expired',
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
    } catch (_) {}

    // Generate a cryptographically secure 32-byte token
    final random = Random.secure();
    final values = List<int>.generate(32, (i) => random.nextInt(256));
    final rawToken = values
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final tokenHash = CorrectionRequest.hashToken(rawToken);

    final now = DateTime.now();
    final expiresAt = now.add(validity).toIso8601String();
    final reqDocRef = _correctionRequestsRef.doc();

    final request = CorrectionRequest(
      id: reqDocRef.id,
      candidateResponseId: candidateResponseId.isNotEmpty
          ? candidateResponseId
          : candidateId,
      candidateId: candidateId,
      linkId: linkId,
      remarks: remarks.trim(),
      status: 'active',
      allowEditing: allowEditing,
      tokenHash: tokenHash,
      createdAt: now.toIso8601String(),
      expiresAt: expiresAt,
      requestedBy: requestedBy,
    );

    batch.set(reqDocRef, request.toMap());

    // Update candidate response and registration link status to 'Correction Requested'
    if (candidateId.isNotEmpty) {
      batch.set(_candidateResponsesRef.doc(candidateId), {
        'status': 'Correction Requested',
        'has_correction_request': true,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }

    if (linkId.isNotEmpty) {
      final linkQuery = await _registrationLinksRef
          .where('link_id', isEqualTo: linkId)
          .limit(1)
          .get();
      if (linkQuery.docs.isNotEmpty) {
        batch.set(linkQuery.docs.first.reference, {
          'link_status': 'Correction Requested',
          'status': 'Correction Requested',
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
    }

    await batch.commit();
    return rawToken;
  }

  @override
  Future<CorrectionRequest?> validateCorrectionToken(String rawToken) async {
    if (rawToken.trim().isEmpty) return null;
    final tokenHash = CorrectionRequest.hashToken(rawToken);

    try {
      final query = await _correctionRequestsRef
          .where('token_hash', isEqualTo: tokenHash)
          .limit(1)
          .get();

      if (query.docs.isEmpty) return null;

      final doc = query.docs.first;
      final request = CorrectionRequest.fromMap(doc.data(), doc.id);

      if (request.status != 'active' || request.usedAt != null) {
        return null;
      }

      if (request.isExpired) {
        await doc.reference.update({
          'status': 'expired',
          'updated_at': FieldValue.serverTimestamp(),
        });
        return null;
      }

      return request;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<CandidateResponse?> getCandidateResponseForCorrection(
    String rawToken,
  ) async {
    final req = await validateCorrectionToken(rawToken);
    if (req == null) return null;

    if (req.candidateId.isNotEmpty) {
      final byCandId = await getCandidateResponseByCandidateId(req.candidateId);
      if (byCandId != null) return byCandId;
    }

    if (req.linkId.isNotEmpty) {
      final byLinkId = await getCandidateResponseByLinkId(req.linkId);
      if (byLinkId != null) return byLinkId;
    }

    return null;
  }

  @override
  Future<List<CorrectionRequest>> getCorrectionRequestsForCandidate(
    String candidateId,
  ) async {
    try {
      final query = await _correctionRequestsRef
          .where('candidate_id', isEqualTo: candidateId)
          .get();
      final list = query.docs
          .map((d) => CorrectionRequest.fromMap(d.data(), d.id))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<bool> submitCandidateCorrection({
    required String rawToken,
    required Employee updatedEmployee,
  }) async {
    final req = await validateCorrectionToken(rawToken);
    if (req == null || !req.isValidActive) return false;

    final batch = _firestore.batch();
    final nowIso = DateTime.now().toIso8601String();

    Employee finalEmp = updatedEmployee;
    if (finalEmp.profileImageUrl.isNotEmpty &&
        (finalEmp.profileImageUrl.startsWith('data:') ||
            finalEmp.profileImageUrl.startsWith('blob:'))) {
      final storageUrl = await _uploadEmployeePhotoToStorage(
        req.candidateId,
        finalEmp.profileImageUrl,
      );
      finalEmp = finalEmp.copyWith(profileImageUrl: storageUrl);
    }

    final candidateResp = CandidateResponse(
      candidateId: req.candidateId,
      linkId: req.linkId,
      organizationId: finalEmp.organizationId,
      employeeData: finalEmp,
      submittedDate: nowIso,
      status: 'Resubmitted',
    );

    if (req.candidateId.isNotEmpty) {
      batch.set(
        _candidateResponsesRef.doc(req.candidateId),
        candidateResp.toMap(),
        SetOptions(merge: true),
      );
    }
    if (req.candidateResponseId.isNotEmpty &&
        req.candidateResponseId != req.candidateId) {
      batch.set(
        _candidateResponsesRef.doc(req.candidateResponseId),
        candidateResp.toMap(),
        SetOptions(merge: true),
      );
    }

    if (req.linkId.isNotEmpty) {
      batch.set(_registrationLinksRef.doc(req.linkId), {
        'link_status': 'Resubmitted',
        'status': 'Resubmitted',
        'submitted_date': nowIso,
        'submitted_by': finalEmp.fullName,
        'employee_name': finalEmp.fullName,
        'employee_id': req.candidateId,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }

    batch.update(_correctionRequestsRef.doc(req.id), {
      'status': 'completed',
      'used_at': nowIso,
      'updated_at': FieldValue.serverTimestamp(),
    });

    await batch.commit();

    // Also update any queried docs
    if (req.linkId.isNotEmpty) {
      final linkQuery = await _registrationLinksRef
          .where('link_id', isEqualTo: req.linkId)
          .get();
      for (final doc in linkQuery.docs) {
        await doc.reference.set({
          'link_status': 'Resubmitted',
          'status': 'Resubmitted',
          'submitted_date': nowIso,
          'submitted_by': finalEmp.fullName,
          'employee_name': finalEmp.fullName,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
    }
    if (req.candidateId.isNotEmpty) {
      final candLinkQuery = await _registrationLinksRef
          .where('employee_id', isEqualTo: req.candidateId)
          .get();
      for (final doc in candLinkQuery.docs) {
        await doc.reference.set({
          'link_status': 'Resubmitted',
          'status': 'Resubmitted',
          'submitted_date': nowIso,
          'submitted_by': finalEmp.fullName,
          'employee_name': finalEmp.fullName,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
    }

    return true;
  }

  @override
  Future<Employee> submitCandidateRegistration({
    required String linkId,
    required Employee candidateData,
  }) async {
    return submitEmployeeRegistration(
      linkId: linkId,
      employeeData: candidateData,
      isSubmit: true,
    );
  }

  @override
  Future<Employee> updateCandidateResponse({
    required String linkId,
    required String candidateId,
    required Employee employeeData,
  }) async {
    final batch = _firestore.batch();
    final nowIso = DateTime.now().toIso8601String();

    final existingResp =
        (candidateId.isNotEmpty
            ? await getCandidateResponseByCandidateId(candidateId)
            : null) ??
        await getCandidateResponseByLinkId(linkId);

    DocumentSnapshot<Map<String, dynamic>>? linkDoc =
        await _safeGetDoc(_registrationLinksRef.doc(linkId));
    if (!linkDoc.exists || linkDoc.data() == null) {
      final query = await _safeGetQuery(
        _registrationLinksRef
            .where('link_id', isEqualTo: linkId)
            .limit(1),
      );
      if (query.docs.isNotEmpty) {
        linkDoc = query.docs.first;
      }
    }

    var resolvedCandId = candidateId.trim();
    if (resolvedCandId.isEmpty || !resolvedCandId.startsWith('CAN-')) {
      final linkEmpId = (linkDoc.exists && linkDoc.data() != null)
          ? (linkDoc.data()!['employee_id']?.toString() ?? '').trim()
          : '';
      if (existingResp != null &&
          existingResp.candidateId.startsWith('CAN-')) {
        resolvedCandId = existingResp.candidateId;
      } else if (linkEmpId.startsWith('CAN-')) {
        resolvedCandId = linkEmpId;
      } else {
        resolvedCandId = await _generateNextCandidateId();
      }
    }

    final rawExistingStatus =
        (existingResp?.status.isNotEmpty == true
                ? existingResp!.status
                : (linkDoc.exists && linkDoc.data() != null
                      ? (linkDoc.data()!['link_status']?.toString() ?? '')
                      : ''))
            .trim();
    final statusLower = rawExistingStatus.toLowerCase();
    final preservedStatus =
        (rawExistingStatus.isEmpty ||
            statusLower == 'pending' ||
            statusLower == 'draft' ||
            statusLower == 'expired')
        ? 'Submitted'
        : rawExistingStatus;

    var finalEmployee = employeeData.copyWith(
      employeeId: resolvedCandId,
      status: preservedStatus,
    );

    if (finalEmployee.profileImageUrl.isNotEmpty) {
      final storageUrl = await _uploadEmployeePhotoToStorage(
        resolvedCandId,
        finalEmployee.profileImageUrl,
      );
      finalEmployee = finalEmployee.copyWith(profileImageUrl: storageUrl);
    }

    final submittedDate = existingResp?.submittedDate.isNotEmpty == true
        ? existingResp!.submittedDate
        : nowIso;

    final candidateResp = CandidateResponse(
      id: existingResp?.id ?? 0,
      candidateId: resolvedCandId,
      linkId: linkId,
      organizationId: finalEmployee.organizationId,
      employeeData: finalEmployee,
      submittedDate: submittedDate,
      status: preservedStatus,
    );

    batch.set(
      _candidateResponsesRef.doc(resolvedCandId),
      candidateResp.toMap(),
      SetOptions(merge: true),
    );

    final targetLinkDocId = linkDoc.exists ? linkDoc.id : linkId;
    batch.set(_registrationLinksRef.doc(targetLinkDocId), {
      'link_id': linkId,
      'link_status': preservedStatus,
      'status': preservedStatus,
      'employee_name': finalEmployee.fullName,
      'employee_id': resolvedCandId,
      'submitted_date': submittedDate,
      if (finalEmployee.organizationId.isNotEmpty)
        'organization_id': finalEmployee.organizationId,
      if (finalEmployee.organizationName.isNotEmpty)
        'organization_name': finalEmployee.organizationName,
      if (finalEmployee.department.isNotEmpty)
        'department': finalEmployee.department,
      if (finalEmployee.designation.isNotEmpty)
        'designation': finalEmployee.designation,
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await _safeCommitBatch(batch);
    return finalEmployee;
  }

  @override
  Future<Employee> convertCandidateToEmployee({
    required String linkId,
    required Employee employeeData,
  }) async {
    String empId = employeeData.employeeId.trim();
    final digits = empId.replaceAll(RegExp(r'\D'), '');
    final numVal = int.tryParse(digits) ?? 0;
    final hasValidPrefix = empId.isNotEmpty &&
        !empId.toUpperCase().startsWith('CAN-') &&
        !empId.toLowerCase().startsWith('pending_') &&
        RegExp(r'^[A-Za-z0-9]{2,10}-\d+$').hasMatch(empId);
    final isValidSeqId = hasValidPrefix && numVal > 0 && numVal < 100000;

    if (!isValidSeqId) {
      final all = await getAllEmployees();
      final existing = all
          .where(
            (e) =>
                (employeeData.aadhaarNumber.isNotEmpty &&
                    e.aadhaarNumber == employeeData.aadhaarNumber) ||
                (employeeData.emailAddress.isNotEmpty &&
                    e.emailAddress.toLowerCase() ==
                        employeeData.emailAddress.toLowerCase()),
          )
          .firstOrNull;

      if (existing != null && existing.employeeId.isNotEmpty && !existing.employeeId.startsWith('CAN-')) {
        empId = existing.employeeId;
      } else {
        // Leave empId empty so addEmployee's Firestore transaction allocates
        // the next organisation-specific sequence code atomically.
        empId = '';
      }
    } else {
      final prefixPart = empId.contains('-')
          ? empId.split('-').first.toUpperCase()
          : await _resolveOrgPrefix(employeeData.organizationName);
      empId = '$prefixPart-${numVal.toString().padLeft(4, '0')}';
    }

    final activeEmployee = employeeData.copyWith(
      employeeId: empId,
      status: 'Active',
      userType: employeeData.userType.isEmpty
          ? 'EMPLOYEE'
          : employeeData.userType,
    );

    final savedEmployee = await addEmployee(activeEmployee);

    await updateRegistrationLinkStatus(
      linkId: linkId,
      linkStatus: 'Registered',
    );

    return savedEmployee;
  }

  /// Generates the next CAN-XXXX candidate ID for registration form submissions.
  /// This sequence is independent from the EMP-XXXX employee ID sequence.
  Future<String> _generateNextCandidateId() async {
    try {
      QuerySnapshot<Map<String, dynamic>> snapshot;
      try {
        snapshot = await _candidateResponsesRef
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 4));
      } catch (_) {
        snapshot = await _candidateResponsesRef.get();
      }
      int maxNum = 0;
      for (final doc in snapshot.docs) {
        final code = (doc.data()['candidate_id'] as String?) ?? doc.id;
        if (!code.startsWith('CAN-')) continue;
        final numPart = code.replaceAll(RegExp(r'[^0-9]'), '');
        if (numPart.isNotEmpty) {
          final val = int.tryParse(numPart) ?? 0;
          if (val > maxNum) maxNum = val;
        }
      }
      try {
        final linkSnap = await _registrationLinksRef
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 4));
        for (final doc in linkSnap.docs) {
          final code = (doc.data()['employee_id'] as String?) ?? '';
          if (!code.startsWith('CAN-')) continue;
          final numPart = code.replaceAll(RegExp(r'[^0-9]'), '');
          if (numPart.isNotEmpty) {
            final val = int.tryParse(numPart) ?? 0;
            if (val > maxNum) maxNum = val;
          }
        }
      } catch (_) {}
      final nextNum = maxNum + 1;
      return 'CAN-${nextNum.toString().padLeft(4, '0')}';
    } catch (_) {
      return 'CAN-${DateTime.now().millisecondsSinceEpoch % 100000}';
    }
  }

  /// Returns a globally unique integer sequence ID (< 100000) across all organizations.
  /// Prevents collisions like IGT-0001 and INGT-0001 both receiving id = 1.
  Future<int> _resolveUniqueSequenceId({
    required String docId,
    int? requestedId,
  }) async {
    final usedIds = <int>{};
    if (isInMemory) {
      for (final e in _memoryEmployees) {
        if (e.employeeId.trim().toUpperCase() == docId.trim().toUpperCase()) {
          continue;
        }
        if (e.id > 0 && e.id < 100000) {
          usedIds.add(e.id);
        }
      }
    } else {
      try {
        final snap = await _employeesRef.get();
        for (final doc in snap.docs) {
          if (doc.id.trim().toUpperCase() == docId.trim().toUpperCase()) {
            continue;
          }
          final rawId = doc.data()['id'];
          final existingId = rawId is int
              ? rawId
              : (rawId is num ? rawId.toInt() : int.tryParse('$rawId') ?? 0);
          if (existingId > 0 && existingId < 100000) {
            usedIds.add(existingId);
          }
        }
      } catch (_) {}
    }

    if (requestedId != null &&
        requestedId > 0 &&
        requestedId < 100000 &&
        !usedIds.contains(requestedId)) {
      return requestedId;
    }

    final derived = resolveEmployeeIntegerId(docId, requestedId);
    if (derived > 0 && derived < 100000 && !usedIds.contains(derived)) {
      return derived;
    }

    int maxId = 0;
    for (final id in usedIds) {
      if (id > maxId) maxId = id;
    }
    return maxId + 1;
  }

  /// Resolves both organization ID and normalized employee ID prefix from Firestore.
  Future<({String organizationId, String prefix})> _resolveOrgInfo({
    String? orgId,
    String? orgName,
  }) async {
    if (isInMemory) {
      return (organizationId: orgId?.trim() ?? '', prefix: 'IGT');
    }
    try {
      ({String organizationId, String prefix}) extractInfo(
        String docId,
        Map<String, dynamic> data,
      ) {
        final rawPrefix =
            (data['employee_prefix'] ?? data['employeePrefix'])?.toString().trim() ?? '';
        final cleanPrefix =
            rawPrefix.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
        return (
          organizationId: docId.trim(),
          prefix: cleanPrefix.isNotEmpty ? cleanPrefix : 'IGT',
        );
      }

      final cleanOrgId = orgId?.trim() ?? '';
      if (cleanOrgId.isNotEmpty) {
        final byId = await _firestore.collection('organizations').doc(cleanOrgId).get();
        if (byId.exists && byId.data() != null) {
          return extractInfo(byId.id, byId.data()!);
        }
      }

      final cleanName = orgName?.trim() ?? '';
      if (cleanName.isNotEmpty) {
        final exactSnap = await _firestore
            .collection('organizations')
            .where('name', isEqualTo: cleanName)
            .limit(1)
            .get();
        if (exactSnap.docs.isNotEmpty) {
          return extractInfo(exactSnap.docs.first.id, exactSnap.docs.first.data());
        }

        // Case-insensitive fallback if organization_name casing differs
        final allOrgsSnap = await _firestore.collection('organizations').limit(50).get();
        final targetLower = cleanName.toLowerCase();
        for (final doc in allOrgsSnap.docs) {
          final data = doc.data();
          final dbName = (data['name'] ?? data['organization_name'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          if (dbName == targetLower) {
            return extractInfo(doc.id, data);
          }
        }
      } else {
        final snap = await _firestore.collection('organizations').limit(1).get();
        if (snap.docs.isNotEmpty) {
          return extractInfo(snap.docs.first.id, snap.docs.first.data());
        }
      }
    } catch (_) {}
    return (organizationId: '', prefix: 'IGT');
  }

  /// Resolves the organization's document ID from Firestore by organization name.
  Future<String> _resolveOrgId([String? orgName]) async {
    if (orgName == null || orgName.trim().isEmpty) return '';
    final info = await _resolveOrgInfo(orgName: orgName);
    return info.organizationId;
  }

  /// Resolves the organization's dynamic employee ID prefix from Firestore (e.g. "IGT", "ABC").
  Future<String> _resolveOrgPrefix([String? orgName]) async {
    final info = await _resolveOrgInfo(orgName: orgName);
    return info.prefix;
  }

  int _computeInMemoryMaxSequence(String cleanPrefix) {
    final searchPrefix = '$cleanPrefix-';
    int maxNum = 0;
    for (final emp in _memoryEmployees) {
      if (emp.emailAddress.toLowerCase() == 'rahul.sharma@igreen.com' ||
          emp.employeeId == 'EMP-1001') {
        continue;
      }
      final code = emp.employeeId.trim().toUpperCase();
      if (!code.startsWith(searchPrefix) && !code.startsWith(cleanPrefix)) continue;
      final numPart = code.replaceAll(RegExp(r'[^0-9]'), '');
      if (numPart.isNotEmpty) {
        final val = int.tryParse(numPart) ?? 0;
        if (val > 0 && val < 100000 && val > maxNum) {
          maxNum = val;
        }
      }
    }
    return maxNum;
  }

  Future<int> _computeMaxSequenceForPrefix(String cleanPrefix) async {
    final searchPrefix = '$cleanPrefix-';
    if (isInMemory) {
      return _computeInMemoryMaxSequence(cleanPrefix);
    }

    final snapshot = await _safeGetQuery(_employeesRef);
    int maxNum = 0;
    for (final doc in snapshot.docs) {
      final data = doc.data();
      final email = ((data['email_address'] ?? data['emailAddress']) as String? ?? '').toLowerCase();
      final code = ((data['employee_code'] ?? data['employee_id'] ?? data['employeeId']) as String?) ?? doc.id;
      if (email == 'rahul.sharma@igreen.com' || code == 'EMP-1001') {
        continue;
      }
      final codeUpper = code.trim().toUpperCase();
      if (!codeUpper.startsWith(searchPrefix) && !codeUpper.startsWith(cleanPrefix)) continue;
      final numPart = codeUpper.replaceAll(RegExp(r'[^0-9]'), '');
      if (numPart.isNotEmpty) {
        final val = int.tryParse(numPart) ?? 0;
        if (val > 0 && val < 100000 && val > maxNum) {
          maxNum = val;
        }
      }
    }
    return maxNum;
  }

  /// Read-only preview of the next sequential employee ID for UI forms.
  /// Actual sequence increment and reservation happen atomically in `addEmployee`.
  Future<String> _generateNextEmployeeId({String? prefix}) async {
    final cleanPrefix = (prefix != null && prefix.trim().isNotEmpty)
        ? prefix.trim().replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase()
        : await _resolveOrgPrefix();

    if (isInMemory) {
      final seqVal = _memorySequences[cleanPrefix] ?? 0;
      final scanMax = await _computeMaxSequenceForPrefix(cleanPrefix);
      final nextNum = (seqVal > scanMax ? seqVal : scanMax) + 1;
      return '$cleanPrefix-${nextNum.toString().padLeft(4, '0')}';
    }

    int seqVal = 0;
    try {
      final seqSnap = await _sequencesRef.doc(cleanPrefix).get();
      if (seqSnap.exists && seqSnap.data() != null) {
        seqVal = (seqSnap.data()!['last_number'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}

    if (seqVal > 0) {
      return '$cleanPrefix-${(seqVal + 1).toString().padLeft(4, '0')}';
    }

    final maxNum = await _computeMaxSequenceForPrefix(cleanPrefix);
    final nextNum = maxNum + 1;
    return '$cleanPrefix-${nextNum.toString().padLeft(4, '0')}';
  }

  String _generateRandomCode(int length) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rand = Random();
    return List.generate(
      length,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
  }

  @override
  Future<void> clearAllData() async {
    _memoryEmployees.clear();
    invalidateEmployeeCache();
    try {
      final emps = await _employeesRef.get();
      for (final doc in emps.docs) {
        await doc.reference.delete();
      }
      final links = await _registrationLinksRef.get();
      for (final doc in links.docs) {
        await doc.reference.delete();
      }
      final responses = await _candidateResponsesRef.get();
      for (final doc in responses.docs) {
        await doc.reference.delete();
      }
    } catch (_) {}
  }

  @override
  Future<ColumnPreference?> getColumnPreference(String tableId) async {
    final doc = await _columnPreferencesRef.doc(tableId).get();
    if (doc.exists && doc.data() != null) {
      return ColumnPreference.fromMap(doc.data()!);
    }
    return null;
  }

  @override
  Future<void> saveColumnPreference(ColumnPreference preference) async {
    await _columnPreferencesRef
        .doc(preference.tableId)
        .set(preference.toMap(), SetOptions(merge: true));
  }

  Future<String> _uploadEmployeePhotoToStorage(
    String docId,
    String imagePathOrData,
  ) async {
    if (imagePathOrData.isEmpty ||
        imagePathOrData.startsWith('http://') ||
        imagePathOrData.startsWith('https://')) {
      return imagePathOrData;
    }
    try {
      Uint8List? bytes;
      String ext = 'jpg';

      if (imagePathOrData.startsWith('data:image')) {
        final parts = imagePathOrData.split(',');
        if (parts.length > 1) {
          if (parts[0].contains('png')) {
            ext = 'png';
          } else if (parts[0].contains('webp')) {
            ext = 'webp';
          }
          bytes = base64Decode(parts[1]);
        }
      } else if (kIsWeb || imagePathOrData.startsWith('blob:')) {
        final response = await http.get(Uri.parse(imagePathOrData));
        bytes = response.bodyBytes;
      } else {
        final file = File(imagePathOrData);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        Uint8List uploadBytes = bytes;
        // Compress image if larger than 250KB to keep storage lightweight and fast
        if (uploadBytes.lengthInBytes > 250000) {
          try {
            final decoded = img.decodeImage(uploadBytes);
            if (decoded != null) {
              final resized = (decoded.width > 720 || decoded.height > 720)
                  ? img.copyResize(decoded, width: 720, height: 720)
                  : decoded;
              uploadBytes = Uint8List.fromList(
                img.encodeJpg(resized, quality: 85),
              );
              ext = 'jpg';
            }
          } catch (_) {}
        }

        final storagePath =
            'Employee Photo/${docId}_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final ref = _storage.ref().child(storagePath);
        final contentType = ext == 'png'
            ? 'image/png'
            : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
        UploadTask? uploadTask;
        for (int attempt = 1; attempt <= 3; attempt++) {
          try {
            uploadTask = ref.putData(
              uploadBytes,
              SettableMetadata(contentType: contentType),
            );
            final snapshot = await uploadTask;
            return await snapshot.ref.getDownloadURL();
          } catch (storageErr) {
            if (attempt == 3) rethrow;
            await Future.delayed(Duration(milliseconds: 350 * attempt));
          }
        }
      }
    } catch (e) {
      debugPrint('Firebase Storage upload failed: $e');
    }

    // Safety fallback: If Firebase Storage failed and image string is too large (> 400KB),
    // compress it to a light JPEG base64 to ensure it NEVER exceeds Firestore's 1,048,487 byte document limit.
    if (imagePathOrData.length > 400000) {
      try {
        final commaIdx = imagePathOrData.indexOf(',');
        final rawStr = commaIdx != -1
            ? imagePathOrData.substring(commaIdx + 1)
            : imagePathOrData;
        final rawBytes = base64Decode(rawStr);
        final decoded = img.decodeImage(rawBytes);
        if (decoded != null) {
          final resized = (decoded.width > 600 || decoded.height > 600)
              ? img.copyResize(decoded, width: 600, height: 600)
              : decoded;
          final compressedJpg = img.encodeJpg(resized, quality: 80);
          return 'data:image/jpeg;base64,${base64Encode(compressedJpg)}';
        }
      } catch (_) {}
    }

    return imagePathOrData;
  }

  @override
  Future<List<Map<String, dynamic>>> checkEmployeesWithoutAssignedSchedule() async {
    final all = await getAllEmployees();
    final issues = <Map<String, dynamic>>[];
    for (final emp in all) {
      final empIdUpper = emp.employeeId.trim().toUpperCase();
      if (empIdUpper.startsWith('CAN-') || empIdUpper.startsWith('PENDING_')) {
        continue;
      }
      final s = emp.status.trim().toLowerCase();
      if (s == 'archived' || s == 'deleted') continue;

      final isFixed = emp.workScheduleType == 'Fixed Schedule' ||
          (!emp.isDynamicEmployee && emp.workScheduleType != 'Flexible Schedule');
      if (isFixed) {
        final missingIn = emp.inTime.trim().isEmpty;
        final missingOut = emp.outTime.trim().isEmpty;
        if (missingIn || missingOut) {
          issues.add({
            'employeeId': emp.employeeId,
            'name': '${emp.firstName} ${emp.lastName}'.trim(),
            'workScheduleType': emp.workScheduleType.isEmpty ? 'Unassigned' : emp.workScheduleType,
            'inTime': emp.inTime,
            'outTime': emp.outTime,
            'missing': [
              if (missingIn) 'In-Time',
              if (missingOut) 'Out-Time',
            ].join(', '),
          });
        }
      } else {
        if (emp.requiredWorkingHours <= 0) {
          issues.add({
            'employeeId': emp.employeeId,
            'name': '${emp.firstName} ${emp.lastName}'.trim(),
            'workScheduleType': 'Flexible Schedule',
            'requiredWorkingHours': emp.requiredWorkingHours,
            'missing': 'Required Working Hours',
          });
        }
      }
    }
    return issues;
  }
}
