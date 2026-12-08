import 'attendance_record.dart';
import 'attendance_settings.dart';

class AttendanceVerificationResult {
  const AttendanceVerificationResult({
    required this.allowed,
    required this.similarityScore,
    required this.verificationStatus,
    required this.message,
    required this.capturedImagePath,
  });

  final bool allowed;
  final double similarityScore;
  final String verificationStatus;
  final String message;
  final String capturedImagePath;
}

abstract class AttendanceRepository {
  Future<List<AttendanceRecord>> getAttendanceRecords(int employeeId);
  Future<List<AttendanceRecord>> getAttendanceRecordsForEmployee({
    required int employeeId,
    required String employeeCode,
    String employeeUuid = '',
  });
  Future<List<AttendanceRecord>> getAllAttendanceRecords();
  Future<AttendanceRecord?> getAttendanceRecordForDate(int employeeId, String date);
  Future<AttendanceRecord?> getActiveAttendanceRecord(int employeeId);
  Future<bool> hasAttendanceForDate(int employeeId, String date);
  Future<AttendanceSettings> getAttendanceSettings();
  Future<void> saveAttendanceSettings(AttendanceSettings settings);
  Future<AttendanceVerificationResult> verifyAttendance({
    required int employeeId,
    required String date,
    required String employeeName,
    required String profileImageUrl,
    required String scheduledCheckInTime,
    required double currentLatitude,
    required double currentLongitude,
    bool faceMatched = true,
    double similarityScore = 1.0,
  });
  Future<AttendanceVerificationResult> verifyCheckOut({
    required int employeeId,
    required String date,
    required String employeeName,
    required String profileImageUrl,
    required double currentLatitude,
    required double currentLongitude,
    bool faceMatched = true,
    double similarityScore = 1.0,
  });
  Future<void> markAttendance({
    required int employeeId,
    required String employeeName,
    required String date,
    required String time,
    required String verificationStatus,
    required double similarityScore,
    required String status,
    String notes = '',
  });
  Future<void> checkOut({
    required int employeeId,
    required String date,
    required String checkOutTime,
    required String verificationStatus,
    required double similarityScore,
  });
  Future<void> adminSaveAttendance(AttendanceRecord record);
  Future<void> unmarkAttendance({
    required int employeeId,
    required String date,
  });
  Future<void> logAttendanceAttempt({
    required int employeeId,
    required String employeeName,
    required String date,
    required String time,
    required String verificationStatus,
    required double similarityScore,
    required String message,
  });
  Future<List<Map<String, dynamic>>> getAttendanceAttempts();
  Future<AttendanceVerificationResult> startOdAttendanceSession({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required int assignmentId,
    String purpose = '',
    String destination = '',
    String destinationAddress = '',
    double? latitude,
    double? longitude,
    double? destinationLatitude,
    double? destinationLongitude,
    int destinationRadius = 100,
    bool startOdFromHome = false,
    String? projectCode,
    String? projectId,
    String notes = '',
  });
  Future<AttendanceVerificationResult> completeOdAttendanceSession({
    required int employeeId,
    required String employeeName,
    String employeeCode = '',
    required String date,
    required String time,
    required int assignmentId,
    double? latitude,
    double? longitude,
    double? destinationLatitude,
    double? destinationLongitude,
    int destinationRadius = 100,
    String afterCompletionOption = 'RETURN_TO_OFFICE',
  });
  Future<void> autoResolveMissingCheckOuts({int? employeeId});
  Future<void> recalculateAttendanceForDate(int employeeId, String date);
  Future<void> clearAllAttendanceRecords();
  Future<bool> verifyLocationWithinGeofence({
    required int employeeId,
    required double latitude,
    required double longitude,
  });
  Future<void> startActivitySession({
    required int employeeId,
    required String date,
    required String activityType,
    required String time,
  });
  Future<void> stopActivitySession({
    required int employeeId,
    required String date,
    required String time,
  });
  Future<bool> handleGeofenceExitAutoCheckOut({
    required int employeeId,
    required double currentLatitude,
    required double currentLongitude,
    String? exitTime,
  });
  Future<void> recordLocationInterruption({
    required int employeeId,
    required String date,
    required String startTime,
    String? endTime,
    String reason = 'Location services unavailable',
  });
}
