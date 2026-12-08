import 'on_duty_assignment.dart';

abstract class OnDutyRepository {
  Future<List<OnDutyAssignment>> getAssignmentsForEmployee({
    required int employeeId,
    String? employeeUuid,
    String? employeeCode,
    String? date,
  });

  Future<List<OnDutyAssignment>> getAllAssignments({
    String? date,
    String? statusFilter,
    int? employeeId,
    String? employeeUuid,
    String? employeeUid,
    String? employeeCode,
    String? organizationId,
  });

  Future<OnDutyAssignment?> getActiveAssignmentForEmployee(
    int employeeId, {
    String? employeeUuid,
    String? employeeUid,
    String? employeeCode,
    String? organizationId,
  });

  Future<OnDutyAssignment?> getAssignmentById(int id);

  Future<int> createAssignment(OnDutyAssignment assignment);

  Future<void> updateAssignment(OnDutyAssignment assignment);

  Future<void> updateAssignmentStatus({
    required int id,
    required String status,
    String? actualStartTime,
    String? actualEndTime,
    double? latitude,
    double? longitude,
    String? photoPath,
    int? durationMinutes,
  });

  Future<void> deleteAssignment(int id);

  Future<void> postponeAssignment({
    required int id,
    required String nextDate,
    String? notes,
  });

  Future<void> markAsCompleted({
    required int id,
    required String purposeDetails,
    required List<String> photos,
    double? latitude,
    double? longitude,
  });

  Future<void> markAsNotCompleted({
    required int id,
    required String reason,
    required List<String> photos,
    double? latitude,
    double? longitude,
  });

  Future<void> cancelAssignment({
    required int id,
    required String reason,
    required String photoUrl,
    double? latitude,
    double? longitude,
  });

  Future<void> pauseAssignment({
    required int id,
    required String reason,
    required String photoUrl,
  });

  Future<void> resumeAssignment({
    required int id,
    required String photoUrl,
  });
}
