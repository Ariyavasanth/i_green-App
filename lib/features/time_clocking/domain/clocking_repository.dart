import 'clock_entry.dart';

abstract class ClockingRepository {
  Future<List<ClockEntry>> getClockEntries({
    String? employeeId,
    String? employeeUuid,
    DateTime? date,
  });

  Future<ClockEntry?> getActiveEntry(String employeeId, {String? employeeUuid});

  Future<List<ClockEntry>> getAllActiveEntries();

  Future<void> startClockEntry(ClockEntry entry);

  Future<void> clockOutActiveEntry(
    String employeeId, {
    String? employeeUuid,
    DateTime? time,
  });

  Future<void> adminClockOutEntry(String id, DateTime endTime);

  Future<double> getTotalWorkHours(
    String employeeId,
    DateTime date, {
    String? employeeUuid,
  });

  Future<double> getTotalBreakHours(
    String employeeId,
    DateTime date, {
    String? employeeUuid,
  });
}
