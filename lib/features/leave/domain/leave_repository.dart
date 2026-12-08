import 'holiday.dart';
import 'leave_request.dart';
import 'leave_balance.dart';
import 'leave_type.dart';
import 'salary_calculation.dart';
import 'permission_allowance.dart';
import 'leave_overlap_validator.dart';
import '../../payroll/domain/payroll.dart';

abstract class LeaveRepository {
  Future<List<LeaveRequest>> getLeaveRequests(
    int employeeId, {
    String? employeeUuid,
    String? employeeCode,
  });
  Future<List<LeaveRequest>> getAllLeaveRequests();
  Future<LeaveOverlapResult> checkLeaveOverlap({
    required int employeeId,
    String? employeeUuid,
    String? employeeCode,
    required String fromDate,
    required String toDate,
    required bool isHalfDay,
    String? halfDayPeriod,
    int? excludeRequestId,
  });
  Future<void> submitLeaveRequest(LeaveRequest request);
  Future<void> updateLeaveRequest(LeaveRequest request);
  Future<void> approveLeaveRequest(
    int id,
    String adminName, {
    String approvalMode = 'as_calculated', // 'as_calculated', 'custom_split', 'all_paid', 'all_lop'
    String? overrideReason,
    LeaveRequest? fallbackRequest,
    List<String>? customApprovedDates,
    List<String>? customLopDates,
  });
  Future<void> denyLeaveRequest(int id, String adminName, {String? reason, LeaveRequest? fallbackRequest});
  Future<void> cancelLeaveRequest(int id, String employeeName);
  Future<List<LeaveRequest>> getLeaveRequestsForCalendar();
  Future<List<LeaveBalance>> getLeaveBalances(
    int employeeId, {
    String? employeeUuid,
    String? employeeCode,
  });
  Future<LeaveBalance> getLeaveBalance(
    int employeeId,
    String leaveType, {
    String? employeeUuid,
    String? employeeCode,
  });
  Future<List<LeaveType>> getLeaveTypes();
  Future<void> addLeaveType(LeaveType leaveType);
  Future<void> updateLeaveType(LeaveType leaveType);
  Future<void> deleteLeaveType(int id);
  Future<List<Map<String, dynamic>>> getEmployeeOverrides();
  Future<void> addEmployeeOverride(Map<String, dynamic> override);
  Future<void> deleteEmployeeOverride(int id);

  Future<SalaryCalculation> calculateSalaryAndLop(
    int employeeId,
    int year,
    int month, {
    String? employeeUuid,
    String? employeeCode,
    int workingDays = 30,
    DateTime? startDate,
    DateTime? endDateExclusive,
    PayrollSettings? settings,
  });
  Future<List<Map<String, dynamic>>> getAuditLogs(int leaveRequestId);
  Future<PermissionAllowance> getPermissionAllowance(
    int employeeId,
    DateTime month, {
    String? employeeUuid,
    String? employeeCode,
  });
  Future<List<String>> getHolidays();
  Future<List<Holiday>> getHolidayList();
  Future<void> addHoliday(Holiday holiday);
  Future<void> addHolidays(List<Holiday> holidays);
  Future<void> updateHoliday(Holiday holiday);
  Future<void> deleteHoliday(String id);
}

