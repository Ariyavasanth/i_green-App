import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../leave/domain/leave_request.dart';
import '../../leave/providers/leave_providers.dart';
import '../data/firebase_attendance_repository.dart';
import '../domain/attendance_record.dart';
import '../domain/attendance_repository.dart';
export '../../app_shell/presentation/app_shell.dart' show attendanceActiveTabProvider;

final attendanceRepositoryProvider = Provider<AttendanceRepository>(
  (ref) => FirebaseAttendanceRepository(),
);

final attendanceRecordsProvider = FutureProvider.family<List<AttendanceRecord>, int>(
  (ref, employeeId) => ref.watch(attendanceRepositoryProvider).getAttendanceRecords(employeeId),
);

final attendanceRecordsForEmployeeProvider = FutureProvider.family<
  List<AttendanceRecord>,
  ({int employeeId, String employeeCode, String employeeUuid})
>(
  (ref, key) => ref.watch(attendanceRepositoryProvider).getAttendanceRecordsForEmployee(
    employeeId: key.employeeId,
    employeeCode: key.employeeCode,
    employeeUuid: key.employeeUuid,
  ),
);

final allAttendanceRecordsProvider = FutureProvider<List<AttendanceRecord>>(
  (ref) => ref.watch(attendanceRepositoryProvider).getAllAttendanceRecords(),
);

final todayAttendanceRecordProvider = FutureProvider.family<AttendanceRecord?, int>(
  (ref, employeeId) => ref.watch(attendanceRepositoryProvider).getActiveAttendanceRecord(employeeId),
);

final attendanceAttemptsProvider = FutureProvider<List<Map<String, dynamic>>>(
  (ref) => ref.watch(attendanceRepositoryProvider).getAttendanceAttempts(),
);

final attendanceLeaveRequestsProvider = leaveRequestsProvider;
