import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../attendance/domain/attendance_record.dart';
import '../../../attendance/domain/attendance_status_helper.dart';
import '../../../employee/domain/employee.dart';
import '../../../leave/domain/leave_request.dart';
import '../../../on_duty/domain/on_duty_assignment.dart';
import '../../../permission/domain/permission_request.dart';
import '../../../site_visit_attendance/domain/site_visit_record.dart';

class AttendanceMatrixView extends StatefulWidget {
  const AttendanceMatrixView({
    super.key,
    required this.focusedMonth,
    required this.employees,
    required this.records,
    this.siteVisits,
    this.leaves,
    this.onDutyAssignments,
    this.holidays,
    this.permissions,
    required this.onCellTap,
    this.onSiteCellTap,
  });

  final DateTime focusedMonth;
  final List<Employee> employees;
  final List<AttendanceRecord> records;
  final List<SiteVisitRecord>? siteVisits;
  final List<LeaveRequest>? leaves;
  final List<OnDutyAssignment>? onDutyAssignments;
  final List<String>? holidays;
  final List<PermissionRequest>? permissions;
  final void Function(
    Employee employee,
    DateTime date,
    AttendanceRecord? record,
    AttendanceStatusInfo? statusInfo,
  ) onCellTap;
  final void Function(
    Employee employee,
    DateTime date,
    List<SiteVisitRecord> dayVisits,
    List<OnDutyAssignment> dayOD,
  )? onSiteCellTap;

  @override
  State<AttendanceMatrixView> createState() => _AttendanceMatrixViewState();
}

class _AttendanceMatrixViewState extends State<AttendanceMatrixView> {
  final ScrollController _horizontalScrollController = ScrollController();

  @override
  void dispose() {
    _horizontalScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final year = widget.focusedMonth.year;
    final month = widget.focusedMonth.month;
    final daysInMonth = DateTime(year, month + 1, 0).day;

    // Index records by unique employee identifier + date string "DD-MM-YYYY"
    final recordMap = <String, AttendanceRecord>{};
    for (final r in widget.records) {
      final dt = _parseKey(r.date);
      final dateKey = dt != null
          ? '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}'
          : r.date;

      if (r.employeeUuid.isNotEmpty) {
        recordMap['uuid_${r.employeeUuid}_$dateKey'] = r;
      }
      if (r.employeeCode.isNotEmpty) {
        final codeUpper = r.employeeCode.trim().toUpperCase();
        recordMap['${codeUpper}_$dateKey'] = r;
        final rNum = int.tryParse(codeUpper.replaceAll(RegExp(r'\D'), '')) ?? 0;
        if (rNum > 0) {
          recordMap['num_${rNum}_$dateKey'] = r;
          recordMap['IGT-${rNum.toString().padLeft(4, '0')}_$dateKey'] = r;
          recordMap['IGT-${rNum}_$dateKey'] = r;
        }
      }
      if (r.employeeId != 0) {
        recordMap['${r.employeeId}_$dateKey'] = r;
        recordMap['num_${r.employeeId}_$dateKey'] = r;
      }
      if (r.employeeName.isNotEmpty) {
        recordMap['${r.employeeName.trim().toLowerCase()}_$dateKey'] = r;
      }
    }

    final siteVisitMap = <String, List<SiteVisitRecord>>{};
    for (final v in widget.siteVisits ?? const <SiteVisitRecord>[]) {
      final dt = _parseKey(v.visitDate);
      final dateKey = dt != null
          ? '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}'
          : v.visitDate;
      if (v.employeeUuid.isNotEmpty) {
        siteVisitMap.putIfAbsent('uuid_${v.employeeUuid}_$dateKey', () => []).add(v);
      }
      if (v.employeeCode.isNotEmpty) {
        siteVisitMap.putIfAbsent('${v.employeeCode.trim().toUpperCase()}_$dateKey', () => []).add(v);
      }
      if (v.employeeId != 0) {
        siteVisitMap.putIfAbsent('${v.employeeId}_$dateKey', () => []).add(v);
      }
      if (v.employeeName.trim().isNotEmpty) {
        siteVisitMap.putIfAbsent('${v.employeeName.trim().toLowerCase()}_$dateKey', () => []).add(v);
      }
    }

    final odMap = <String, List<OnDutyAssignment>>{};
    for (final od in widget.onDutyAssignments ?? const <OnDutyAssignment>[]) {
      final dt = _parseKey(od.date);
      final dateKey = dt != null
          ? '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}'
          : od.date;
      if (od.employeeUuid.isNotEmpty) {
        odMap.putIfAbsent('uuid_${od.employeeUuid}_$dateKey', () => []).add(od);
      }
      if (od.employeeCode != null && od.employeeCode!.trim().isNotEmpty) {
        odMap.putIfAbsent('${od.employeeCode!.trim().toUpperCase()}_$dateKey', () => []).add(od);
      }
      if (od.employeeId != 0) {
        odMap.putIfAbsent('${od.employeeId}_$dateKey', () => []).add(od);
      }
      if (od.employeeName.trim().isNotEmpty) {
        odMap.putIfAbsent('${od.employeeName.trim().toLowerCase()}_$dateKey', () => []).add(od);
      }
    }

    if (widget.employees.isEmpty) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        padding: const EdgeInsets.symmetric(vertical: 40),
        alignment: Alignment.center,
        child: const Text('No employee profiles found in database.'),
      );
    }

    const double leftColWidth = 160.0;
    const double dayColWidth = 44.0;
    const double rowHeight = 56.0;
    const double headerHeight = 48.0;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sticky Column Grid Layout
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── FROZEN/STICKY FIRST COLUMN (Employee Names) ──
              Container(
                width: leftColWidth,
                decoration: const BoxDecoration(
                  border: Border(right: BorderSide(color: Color(0xFFF1F5F9), width: 1.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header Cell
                    Container(
                      height: headerHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      color: const Color(0xFFFAFAFA),
                      alignment: Alignment.centerLeft,
                      child: const Text(
                        'Employee',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Divider(height: 1, color: Color(0xFFF1F5F9)),
                    // Rows
                    for (final emp in widget.employees) ...[
                      Container(
                        height: rowHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.centerLeft,
                        child: Row(
                          children: [
                            _buildEmployeeAvatar(emp),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    emp.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    emp.employeeId.isNotEmpty
                                        ? emp.employeeId
                                        : (emp.id > 0 ? emp.id.toString() : ''),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF94A3B8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: Color(0xFFF1F5F9)),
                    ],
                  ],
                ),
              ),

              // ── SCROLLABLE RIGHT GRID (Days 1..N) ──
              Expanded(
                child: Scrollbar(
                  controller: _horizontalScrollController,
                  thumbVisibility: true,
                  trackVisibility: true,
                  interactive: true,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      dragDevices: const {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.trackpad,
                      },
                    ),
                    child: SingleChildScrollView(
                      controller: _horizontalScrollController,
                      scrollDirection: Axis.horizontal,
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SizedBox(
                    width: daysInMonth * dayColWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Header row for days 1..daysInMonth with Day + DayOfWeek
                        Container(
                          height: headerHeight,
                          color: const Color(0xFFFAFAFA),
                          child: Row(
                            children: [
                              for (int day = 1; day <= daysInMonth; day++) ...[
                                () {
                                  final dt = DateTime(year, month, day);
                                  final dayOfWeek = DateFormat('EEE').format(dt);
                                  return SizedBox(
                                    width: dayColWidth,
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          '$day',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                            color: Color(0xFF1E293B),
                                          ),
                                        ),
                                        Text(
                                          dayOfWeek,
                                          style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF94A3B8),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }(),
                              ],
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: Color(0xFFF1F5F9)),
                        // Data rows
                        for (final emp in widget.employees) ...[
                          SizedBox(
                            height: rowHeight,
                            child: Row(
                              children: [
                                for (int day = 1; day <= daysInMonth; day++)
                                  SizedBox(
                                    width: dayColWidth,
                                    child: Center(
                                      child: _buildDayCell(emp, day, month, year, recordMap, siteVisitMap, odMap),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const Divider(height: 1, color: Color(0xFFF1F5F9)),
                        ],
                      ],
                    ),
                  ),
                ),
                ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  DateTime? _parseKey(String value) {
    final cleaned = value.trim();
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

  Widget _buildDayCell(
    Employee emp,
    int day,
    int month,
    int year,
    Map<String, AttendanceRecord> recordMap,
    Map<String, List<SiteVisitRecord>> siteVisitMap,
    Map<String, List<OnDutyAssignment>> odMap,
  ) {
    final date = DateTime(year, month, day);
    final dateStr = '${day.toString().padLeft(2, '0')}-${month.toString().padLeft(2, '0')}-$year';

    final empUuid = emp.employeeUuid.trim();
    final empCodeUpper = emp.employeeId.trim().toUpperCase();
    final empNameLower = emp.fullName.trim().toLowerCase();

    final empNum = int.tryParse(empCodeUpper.replaceAll(RegExp(r'\D'), '')) ?? emp.id;

    // 0. Canonical match: employee_uuid
    AttendanceRecord? record;
    if (empUuid.isNotEmpty) {
      record = recordMap['uuid_${empUuid}_$dateStr'];
    }
    // 1. Primary match: specific employee code (e.g. 'IGT-0217' or 'IGT-217')
    if (record == null && empCodeUpper.isNotEmpty) {
      record = recordMap['${empCodeUpper}_$dateStr'];
    }
    // Try padded / unpadded variants
    if (record == null && empNum > 0) {
      record = recordMap['IGT-${empNum.toString().padLeft(4, '0')}_$dateStr'] ??
          recordMap['IGT-${empNum}_$dateStr'] ??
          recordMap['num_${empNum}_$dateStr'];
    }
    // 2. Secondary match: specific full name (isolated from other employee codes)
    if (record == null && empNameLower.isNotEmpty) {
      final cand = recordMap['${empNameLower}_$dateStr'];
      if (cand != null) {
        final cCode = cand.employeeCode.trim().toUpperCase();
        final cNum = int.tryParse(cCode.replaceAll(RegExp(r'\D'), '')) ?? cand.employeeId;
        if (cCode.isEmpty || cCode == empCodeUpper || (cNum > 0 && empNum > 0 && cNum == empNum)) {
          record = cand;
        }
      }
    }
    // 3. Fallback: integer ID (strictly isolated from other employee codes)
    if (record == null && emp.id != 0) {
      final cand = recordMap['${emp.id}_$dateStr'] ?? (empNum > 0 ? recordMap['num_${empNum}_$dateStr'] : null);
      if (cand != null) {
        final cCode = cand.employeeCode.trim().toUpperCase();
        final cNum = int.tryParse(cCode.replaceAll(RegExp(r'\D'), '')) ?? cand.employeeId;
        if (cCode.isEmpty || cCode == empCodeUpper || (cNum > 0 && empNum > 0 && cNum == empNum)) {
          record = cand;
        }
      }
    }

    final statusInfo = AttendanceStatusHelper.resolveStatus(
      employee: emp,
      date: date,
      record: record,
      leaves: widget.leaves,
      onDutyAssignments: widget.onDutyAssignments,
      holidays: widget.holidays,
      permissions: widget.permissions,
      referenceDate: (widget.focusedMonth.year == DateTime.now().year && widget.focusedMonth.month == DateTime.now().month)
          ? null
          : DateTime(year, month, day, 23, 59),
    );

    Color bgColor = statusInfo?.bgColor ?? const Color(0xFFF8FAFC);
    Color textColor = statusInfo?.textColor ?? const Color(0xFF94A3B8);
    String codeStr = statusInfo?.code ?? '-';

    final isBeforeJoining = statusInfo == AttendanceStatusInfo.beforeJoining;
    final isNotTracked = !emp.isAttendanceTracked && record == null && statusInfo == null;
    final reqHours = (isBeforeJoining || isNotTracked) ? 0.0 : emp.requiredWorkingHours;
    final isActiveSession = record != null && record.checkInTime.isNotEmpty && record.checkOutTime.isEmpty;
    final totalHoursStr = record != null
        ? (isActiveSession ? 'In Progress' : record.formattedTotalHours)
        : (statusInfo == AttendanceStatusInfo.absent ? '0hr' : '--');
    final shortfallStr = record != null
        ? (isActiveSession ? '0hr' : record.formattedShortfall(reqHours))
        : (statusInfo == AttendanceStatusInfo.absent ? '${reqHours.toStringAsFixed(1)}hr' : '0hr');

    final tooltipMsg = isBeforeJoining
        ? '${emp.fullName}\nDate: $dateStr\nStatus: Before Joining (Not Applicable)\nTotal Hours: 0hr\nReq Hours: 0.0hr\nShortfall: 0hr'
        : (isNotTracked
            ? '${emp.fullName}\nDate: $dateStr\nStatus: Not Applicable (-)\nTotal Hours: --\nReq Hours: 0.0hr\nShortfall: 0hr'
            : (record != null
                ? '${emp.fullName} (${emp.employeeId.isNotEmpty ? emp.employeeId : emp.id})\nDate: $dateStr\nStatus: ${isActiveSession ? "In Progress" : (statusInfo?.label ?? record.status)}\nIn: ${record.formattedCheckInTime}\nOut: ${record.checkOutTime.isNotEmpty ? record.formattedCheckOutTime : "--:--"}\nOffice: ${record.formattedOfficeHours}\nOD: ${record.formattedOdHours}\nLunch: ${record.formattedLunchHours}\nTea: ${record.formattedTeaBreakHours}\nMeeting/Other: ${record.formattedMeetingOtherHours}\nTotal Hours: $totalHoursStr\nReq Hours: ${reqHours.toStringAsFixed(1)}hr\nShortfall: $shortfallStr'
                : (statusInfo == AttendanceStatusInfo.absent
                    ? '${emp.fullName}\nDate: $dateStr\nStatus: Absent\nTotal Hours: 0hr\nReq Hours: ${reqHours.toStringAsFixed(1)}hr\nShortfall: ${reqHours.toStringAsFixed(1)}hr'
                    : '${emp.fullName}\nDate: $dateStr\nStatus: ${statusInfo?.label ?? "Not Marked"}')));

    final dayVisits = <SiteVisitRecord>[];
    final seenVisitKeys = <String>{};
    for (final v in [
      if (empUuid.isNotEmpty) ...?siteVisitMap['uuid_${empUuid}_$dateStr'],
      if (empCodeUpper.isNotEmpty) ...?siteVisitMap['${empCodeUpper}_$dateStr'],
      if (emp.id > 0) ...?siteVisitMap['${emp.id}_$dateStr'],
      if (empNum > 0 && empNum != emp.id) ...?siteVisitMap['${empNum}_$dateStr'],
      if (empNameLower.isNotEmpty) ...?siteVisitMap['${empNameLower}_$dateStr'],
    ]) {
      final vKey = v.id > 0 ? 'id_${v.id}' : '${v.siteName}_${v.visitTime}';
      if (seenVisitKeys.add(vKey)) dayVisits.add(v);
    }

    final dayOD = <OnDutyAssignment>[];
    final seenOdKeys = <String>{};
    for (final od in [
      if (empUuid.isNotEmpty) ...?odMap['uuid_${empUuid}_$dateStr'],
      if (empCodeUpper.isNotEmpty) ...?odMap['${empCodeUpper}_$dateStr'],
      if (emp.id > 0) ...?odMap['${emp.id}_$dateStr'],
      if (empNum > 0 && empNum != emp.id) ...?odMap['${empNum}_$dateStr'],
      if (empNameLower.isNotEmpty) ...?odMap['${empNameLower}_$dateStr'],
    ]) {
      final oKey = od.id > 0 ? 'id_${od.id}' : '${od.date}_${od.purpose}';
      if (seenOdKeys.add(oKey)) dayOD.add(od);
    }

    final scheduleLower = emp.workScheduleType.trim().toLowerCase();
    final isSiteEmployee = emp.isDynamicEmployee ||
        scheduleLower.contains('site') ||
        scheduleLower.contains('flexible') ||
        scheduleLower.contains('field');

    if (dayVisits.isNotEmpty && (record == null || isSiteEmployee)) {
      final badgeText = dayVisits.length > 1 ? '${dayVisits.length}S' : 'SV';
      return Tooltip(
        message: '${emp.fullName}\nDate: $dateStr\nSite Visits: ${dayVisits.length}\nTap to view site photos & timeline',
        child: InkWell(
          onTap: () {
            if (widget.onSiteCellTap != null) {
              widget.onSiteCellTap!(emp, date, dayVisits, dayOD);
            } else {
              widget.onCellTap(emp, date, record, statusInfo);
            }
          },
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 32,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF9CC70A).withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: const Color(0xFF9CC70A),
                width: 1,
              ),
            ),
            child: Text(
              badgeText,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: Color(0xFF414A51),
              ),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: tooltipMsg,
      child: InkWell(
        onTap: () {
          if (isSiteEmployee && dayOD.isNotEmpty && widget.onSiteCellTap != null) {
            widget.onSiteCellTap!(emp, date, dayVisits, dayOD);
          } else {
            widget.onCellTap(emp, date, record, statusInfo);
          }
        },
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 32,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: statusInfo != null ? textColor.withValues(alpha: 0.25) : const Color(0xFFE2E8F0),
            ),
          ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                codeStr,
                style: TextStyle(
                  fontSize: codeStr.length > 2 ? 9.5 : 11,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
              ),
            ),
        ),
      ),
    );
  }

  Widget _buildEmployeeAvatar(Employee emp) {
    final imgUrl = emp.profileImageUrl.trim();
    final initials = emp.fullName.trim().isNotEmpty
        ? emp.fullName.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join('').toUpperCase()
        : 'E';

    ImageProvider? imageProvider;
    if (imgUrl.isNotEmpty) {
      if (imgUrl.startsWith('http://') || imgUrl.startsWith('https://')) {
        imageProvider = NetworkImage(imgUrl);
      } else if (imgUrl.startsWith('data:image') || imgUrl.contains(';base64,')) {
        try {
          final base64Str = imgUrl.contains(',') ? imgUrl.split(',').last : imgUrl;
          final cleaned = base64Str.replaceAll(RegExp(r'\s+'), '');
          final bytes = base64Decode(cleaned);
          if (bytes.isNotEmpty) {
            imageProvider = MemoryImage(bytes);
          }
        } catch (_) {}
      } else if (imgUrl.length > 50) {
        try {
          final cleaned = imgUrl.replaceAll(RegExp(r'\s+'), '');
          final bytes = base64Decode(cleaned);
          if (bytes.isNotEmpty) {
            imageProvider = MemoryImage(bytes);
          }
        } catch (_) {}
      }
    }

    if (imageProvider != null) {
      return Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: const Color(0xFF9CC70A).withValues(alpha: 0.2),
          shape: BoxShape.circle,
        ),
        clipBehavior: Clip.antiAlias,
        child: Image(
          image: imageProvider,
          width: 30,
          height: 30,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Center(
            child: Text(
              initials,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Color(0xFF414A51),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: const Color(0xFF9CC70A).withValues(alpha: 0.2),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          initials,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Color(0xFF414A51),
          ),
        ),
      ),
    );
  }
}
