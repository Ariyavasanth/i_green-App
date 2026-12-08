import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../employee/domain/employee.dart';
import '../../leave/domain/leave_request.dart';
import '../../on_duty/domain/on_duty_assignment.dart';
import '../../permission/domain/permission_enums.dart';
import '../../permission/domain/permission_request.dart';
import 'attendance_record.dart';

enum AttendanceStatusInfo {
  present('P', 'Present', Color(0xFFDCFCE7), Color(0xFF16A34A)),
  late('L', 'Late', Color(0xFFFFEDD5), Color(0xFFEA580C)),
  absent('A', 'Absent', Color(0xFFFEE2E2), Color(0xFFDC2626)),
  onLeave('OL', 'On Leave', Color(0xFFFEF9C3), Color(0xFFCA8A04)),
  lop('LOP', 'Loss of Pay', Color(0xFFFFEDD5), Color(0xFFC2410C)),
  onDuty('OD', 'On Duty', Color(0xFFE0F2FE), Color(0xFF0284C7)),
  missingCheckout('MC', 'Missing Checkout', Color(0xFFF3E8FF), Color(0xFF9333EA)),
  insufficientHours('IH', 'Insufficient Hours', Color(0xFFFFEDD5), Color(0xFFD97706)),
  holiday('H', 'Holiday', Color(0xFFF3E8FF), Color(0xFF7C3AED)),
  weeklyOff('WO', 'Weekly Off', Color(0xFFF1F5F9), Color(0xFF64748B)),
  beforeJoining('BJ', 'Before Joining', Color(0xFFF1F5F9), Color(0xFF94A3B8));

  final String code;
  final String label;
  final Color bgColor;
  final Color textColor;

  const AttendanceStatusInfo(this.code, this.label, this.bgColor, this.textColor);
}

class AttendanceStatusHelper {
  static AttendanceStatusInfo? resolveStatus({
    required Employee employee,
    required DateTime date,
    required AttendanceRecord? record,
    List<LeaveRequest>? leaves,
    List<OnDutyAssignment>? onDutyAssignments,
    List<String>? holidays,
    List<PermissionRequest>? permissions,
    DateTime? referenceDate,
  }) {
    final now = referenceDate ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final targetDate = DateTime(date.year, date.month, date.day);
    final dateStr = '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';

    // 0. Date of Joining (DOJ) minimum valid attendance date check:
    // Any date prior to employee.joiningDate MUST be treated as Before Joining.
    if (employee.joiningDate.trim().isNotEmpty) {
      final joinDt = _parseDate(employee.joiningDate);
      if (joinDt != null) {
        final cleanJoin = DateTime(joinDt.year, joinDt.month, joinDt.day);
        if (targetDate.isBefore(cleanJoin)) {
          return AttendanceStatusInfo.beforeJoining;
        }
      }
    }

    final curEmpUuid = employee.employeeUuid.trim();
    final curEmpCode = employee.employeeId.trim().toUpperCase();

    // Check if approved permission exists for this employee on this date
    bool hasApprovedPermission = false;
    if (permissions != null && permissions.isNotEmpty) {
      for (final perm in permissions) {
        final permUuid = perm.employeeUuid.trim();
        final permEmpCode = perm.employeeCode.trim().toUpperCase();
        if (curEmpUuid.isNotEmpty && permUuid.isNotEmpty && permUuid != curEmpUuid) {
          continue;
        }
        if (curEmpCode.isNotEmpty && permEmpCode.isNotEmpty && permEmpCode != curEmpCode) {
          continue;
        }
        final isEmpMatch = (curEmpUuid.isNotEmpty && permUuid == curEmpUuid) ||
            perm.employeeId == employee.id ||
            (curEmpCode.isNotEmpty && permEmpCode == curEmpCode) ||
            (perm.employeeName.trim().toLowerCase() == employee.fullName.trim().toLowerCase() && employee.fullName.trim().isNotEmpty);
        final isApproved = perm.status == PermissionStatus.approved;
        if (isEmpMatch && isApproved) {
          final pDate = DateTime(perm.date.year, perm.date.month, perm.date.day);
          if (pDate == targetDate) {
            hasApprovedPermission = true;
            break;
          }
        }
      }
    }

    // 1. If an explicit AttendanceRecord exists (prefer employee_uuid, else code/ID)
    final recEmpUuid = record?.employeeUuid.trim() ?? '';
    final recEmpCode = record?.employeeCode.trim().toUpperCase() ?? '';
    final recNum = int.tryParse(recEmpCode.replaceAll(RegExp(r'\D'), '')) ?? (record?.employeeId ?? 0);
    final curNum = int.tryParse(curEmpCode.replaceAll(RegExp(r'\D'), '')) ?? employee.id;
    final isUuidMatch = curEmpUuid.isNotEmpty && recEmpUuid.isNotEmpty
        ? curEmpUuid == recEmpUuid
        : null;
    final isCodeOrIdMatch = isUuidMatch ??
        ((recEmpCode == curEmpCode) ||
            (recNum > 0 && curNum > 0 && recNum == curNum) ||
            (record != null && record.employeeId > 0 && record.employeeId == employee.id));

    final effectiveRecord = (record != null &&
            ((isUuidMatch == false) ||
                (isUuidMatch == null &&
                    recEmpCode.isNotEmpty &&
                    curEmpCode.isNotEmpty &&
                    !isCodeOrIdMatch)))
        ? null
        : record;

    if (effectiveRecord != null) {
      final stLower = effectiveRecord.status.trim().toLowerCase();

      if (stLower == 'absent') {
        return AttendanceStatusInfo.absent;
      }
      if (stLower == 'lop' || stLower == 'loss of pay') {
        return AttendanceStatusInfo.lop;
      }
      if (stLower.contains('leave') || stLower == 'half day' || stLower == 'ol') {
        return AttendanceStatusInfo.onLeave;
      }
      if (stLower.contains('holiday') || stLower == 'h') {
        return AttendanceStatusInfo.holiday;
      }
      if (stLower.contains('weekly off') || stLower == 'wo') {
        return AttendanceStatusInfo.weeklyOff;
      }
      if (stLower.contains('missing check-out') || stLower.contains('missing checkout') || stLower == 'mc') {
        return AttendanceStatusInfo.missingCheckout;
      }
      if (stLower.contains('insufficient') || stLower == 'ih') {
        if (hasApprovedPermission) {
          return AttendanceStatusInfo.present;
        }
        return AttendanceStatusInfo.insufficientHours;
      }

      // If check-in is present but no check-out on a past day -> Missing Check-Out
      // (Unless it is an active overnight session checked in within the last 24 hours)
      if (targetDate.isBefore(today) &&
          effectiveRecord.effectiveCheckInTime.isNotEmpty &&
          effectiveRecord.checkOutTime.isEmpty) {
        bool isRecentOvernight = false;
        try {
          final inMins = AttendanceSession.parseTimeToMinutes(effectiveRecord.effectiveCheckInTime);
          if (inMins != null) {
            final checkInDt = DateTime(targetDate.year, targetDate.month, targetDate.day, inMins ~/ 60, inMins % 60);
            if (now.difference(checkInDt).inHours < 24) {
              isRecentOvernight = true;
            }
          }
        } catch (_) {}

        if (!isRecentOvernight) {
          return AttendanceStatusInfo.missingCheckout;
        }
      }

      if (stLower == 'late') {
        if (hasApprovedPermission) {
          return AttendanceStatusInfo.present;
        }
        return AttendanceStatusInfo.late;
      }
      final hasOdSession = effectiveRecord.sessions.any((s) => s.isOd);
      final hasOdVerification = effectiveRecord.verificationStatus.toLowerCase().contains('od') ||
          effectiveRecord.checkInVerificationStatus.toLowerCase().contains('od');

      // Check if employee has an active on-duty assignment for this date
      bool hasActiveOdAssignment = false;
      if (onDutyAssignments != null && onDutyAssignments.isNotEmpty) {
        for (final od in onDutyAssignments) {
          final odUuid = od.employeeUuid.trim();
          final odCode = (od.employeeCode ?? '').trim().toUpperCase();
          if (curEmpUuid.isNotEmpty && odUuid.isNotEmpty && odUuid != curEmpUuid) {
            continue;
          }
          if (curEmpCode.isNotEmpty && odCode.isNotEmpty && odCode != curEmpCode) {
            continue;
          }
          final isEmpMatch = (curEmpUuid.isNotEmpty && odUuid == curEmpUuid) ||
              (curEmpCode.isNotEmpty && odCode == curEmpCode) ||
              od.employeeId == employee.id ||
              (curNum > 0 && od.employeeId > 0 && curNum == od.employeeId) ||
              (od.employeeName.trim().isNotEmpty &&
                  employee.fullName.trim().isNotEmpty &&
                  od.employeeName.trim().toLowerCase() == employee.fullName.trim().toLowerCase());
          if (isEmpMatch &&
              od.status.toUpperCase() != 'CANCELLED' &&
              od.status.toUpperCase() != 'REJECTED') {
            final odParsedDate = _parseDate(od.date);
            if (od.date.trim() == dateStr ||
                (odParsedDate != null &&
                    DateTime(odParsedDate.year, odParsedDate.month, odParsedDate.day) == targetDate)) {
              hasActiveOdAssignment = true;
              break;
            }
          }
        }
      }

      if (stLower.contains('on duty') ||
          stLower == 'od' ||
          effectiveRecord.notes.toLowerCase().contains('on duty') ||
          hasOdSession ||
          hasOdVerification ||
          hasActiveOdAssignment) {
        return AttendanceStatusInfo.onDuty;
      }
      if (stLower == 'present' || stLower == 'completed' || stLower == 'checked out') {
        return AttendanceStatusInfo.present;
      }

      return AttendanceStatusInfo.present;
    }

    // 2. Check Leave Requests (Only Approved leaves resolve to On Leave or LOP, isolated by employee_uuid / employeeCode)
    if (leaves != null && leaves.isNotEmpty) {
      for (final leave in leaves) {
        final leaveUuid = leave.employeeUuid.trim();
        final leaveCode = leave.employeeCustomId.trim().toUpperCase();
        if (curEmpUuid.isNotEmpty && leaveUuid.isNotEmpty && leaveUuid != curEmpUuid) {
          continue;
        }
        if (leaveCode.isNotEmpty && curEmpCode.isNotEmpty && leaveCode != curEmpCode) {
          continue;
        }
        final isLeaveEmpMatch = (curEmpUuid.isNotEmpty && leaveUuid == curEmpUuid) ||
            (curEmpCode.isNotEmpty && leaveCode == curEmpCode) ||
            leave.employeeId == employee.id;
        if (isLeaveEmpMatch &&
            leave.status.trim().toLowerCase() == 'approved') {
          final fromDt = _parseDate(leave.fromDate);
          final toDt = _parseDate(leave.toDate) ?? fromDt;
          if (fromDt != null && toDt != null) {
            final fromClean = DateTime(fromDt.year, fromDt.month, fromDt.day);
            final toClean = DateTime(toDt.year, toDt.month, toDt.day);
            if (!targetDate.isBefore(fromClean) && !targetDate.isAfter(toClean)) {
              // Check if specific date was designated as Loss of Pay (LOP)
              bool isLopDate = false;
              if (leave.lopDates.isNotEmpty) {
                for (final ld in leave.lopDates) {
                  if (ld.trim() == dateStr) {
                    isLopDate = true;
                    break;
                  }
                  final parsedLd = _parseDate(ld);
                  if (parsedLd != null && DateTime(parsedLd.year, parsedLd.month, parsedLd.day) == targetDate) {
                    isLopDate = true;
                    break;
                  }
                }
              } else if (leave.approvedDates.isNotEmpty) {
                // If approvedDates is present, any date in the leave window not in approvedDates is LOP
                bool inApproved = false;
                for (final ad in leave.approvedDates) {
                  if (ad.trim() == dateStr) {
                    inApproved = true;
                    break;
                  }
                  final parsedAd = _parseDate(ad);
                  if (parsedAd != null && DateTime(parsedAd.year, parsedAd.month, parsedAd.day) == targetDate) {
                    inApproved = true;
                    break;
                  }
                }
                if (!inApproved) {
                  isLopDate = true;
                }
              } else if (leave.lopDays > 0 || leave.calculatedLopDays > 0) {
                // Fallback for requests approved as split before explicit date arrays
                final effectivePaid = leave.paidDays > 0 ? leave.paidDays : leave.calculatedPaidDays;
                final dayIndex = targetDate.difference(fromClean).inDays;
                if (dayIndex >= effectivePaid) {
                  isLopDate = true;
                }
              }

              if (isLopDate) {
                return AttendanceStatusInfo.lop;
              }
              return AttendanceStatusInfo.onLeave;
            }
          }
        }
      }
    }

    // 3. Check On Duty Assignments (Isolated by employee_uuid / code / integer id)
    if (onDutyAssignments != null && onDutyAssignments.isNotEmpty) {
      for (final od in onDutyAssignments) {
        final odUuid = od.employeeUuid.trim();
        final odCode = (od.employeeCode ?? '').trim().toUpperCase();
        if (curEmpUuid.isNotEmpty && odUuid.isNotEmpty && odUuid != curEmpUuid) {
          continue;
        }
        if (curEmpCode.isNotEmpty && odCode.isNotEmpty && odCode != curEmpCode) {
          continue;
        }
        final isEmpMatch = (curEmpUuid.isNotEmpty && odUuid == curEmpUuid) ||
            (curEmpCode.isNotEmpty && odCode == curEmpCode) ||
            od.employeeId == employee.id ||
            (curNum > 0 && od.employeeId > 0 && curNum == od.employeeId) ||
            (od.employeeName.trim().isNotEmpty &&
                employee.fullName.trim().isNotEmpty &&
                od.employeeName.trim().toLowerCase() == employee.fullName.trim().toLowerCase());
        if (isEmpMatch &&
            od.status.toUpperCase() != 'CANCELLED' &&
            od.status.toUpperCase() != 'REJECTED') {
          if (od.date.trim() == dateStr) {
            return AttendanceStatusInfo.onDuty;
          }
          final odParsedDate = _parseDate(od.date);
          if (odParsedDate != null &&
              DateTime(odParsedDate.year, odParsedDate.month, odParsedDate.day) == targetDate) {
            return AttendanceStatusInfo.onDuty;
          }
        }
      }
    }

    // 4. Check Weekly Off (strictly dynamic per employee)
    bool isWeeklyOff = false;
    final dayName = DateFormat('EEEE').format(date).toLowerCase();
    if (employee.weeklyOffDay.trim().isNotEmpty) {
      final offDays = employee.weeklyOffDay
          .toLowerCase()
          .split(RegExp(r'[,/|]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      isWeeklyOff = offDays.contains(dayName);
    } else {
      isWeeklyOff = date.weekday == DateTime.sunday;
    }

    if (isWeeklyOff) {
      return AttendanceStatusInfo.weeklyOff;
    }

    // 5. Check Holidays
    if (holidays != null && holidays.isNotEmpty) {
      for (final h in holidays) {
        if (h.trim() == dateStr) {
          return AttendanceStatusInfo.holiday;
        }
        final hDt = _parseDate(h);
        if (hDt != null && DateTime(hDt.year, hDt.month, hDt.day) == targetDate) {
          return AttendanceStatusInfo.holiday;
        }
      }
    }

    // 5.5. Non-Attendance Tracked Employees (e.g. Super Admin):
    // If no explicit attendance record, leave, or OD exists for this date, do NOT auto-mark Absent ('A') for past dates.
    // Instead return null, which renders as the neutral '-' status.
    if (!employee.isAttendanceTracked) {
      return null;
    }

    // 6. Historical Past Working Day Check:
    if (targetDate.isBefore(today)) {
      return AttendanceStatusInfo.absent;
    }

    // 7. Today or Future date with no attendance -> return null (renders '-')
    return null;
  }

  static DateTime? _parseDate(String val) {
    final cleaned = val.trim();
    if (cleaned.isEmpty) return null;

    try {
      final isoDate = DateTime.tryParse(cleaned);
      if (isoDate != null) return isoDate;

      final patterns = [
        'dd-MM-yyyy',
        'dd/MM/yyyy',
        'yyyy/MM/dd',
        'yyyy-MM-dd',
        'dd-MMM-yyyy',
        'dd MMM yyyy',
        'MMM dd, yyyy',
        'dd-MMM-yy',
      ];

      for (final pattern in patterns) {
        try {
          final parsed = DateFormat(pattern).tryParse(cleaned);
          if (parsed != null) return parsed;
        } catch (_) {}
      }

      final parts = cleaned.replaceAll('/', '-').split('-');
      if (parts.length == 3) {
        int year, month, day;
        if (parts[0].length == 4) {
          year = int.parse(parts[0]);
          month = _parseMonthToken(parts[1]);
          day = int.parse(parts[2]);
        } else {
          day = int.parse(parts[0]);
          month = _parseMonthToken(parts[1]);
          year = int.parse(parts[2].length == 2 ? '20${parts[2]}' : parts[2]);
        }
        return DateTime(year, month, day);
      }
    } catch (_) {}
    return null;
  }

  static int _parseMonthToken(String token) {
    final parsedInt = int.tryParse(token);
    if (parsedInt != null) return parsedInt;

    final lower = token.trim().toLowerCase();
    const monthNames = [
      'jan', 'feb', 'mar', 'apr', 'may', 'jun',
      'jul', 'aug', 'sep', 'oct', 'nov', 'dec'
    ];
    for (int i = 0; i < monthNames.length; i++) {
      if (lower.startsWith(monthNames[i])) {
        return i + 1;
      }
    }
    throw FormatException('Invalid month: $token');
  }
}
