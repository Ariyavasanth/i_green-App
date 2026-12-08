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

    // Index records canonically by employee_uuid + date and grouped by date for
    // strict cross-org fallback filtering (avoiding overwriting id=1 collisions).
    final recordUuidMap = <String, AttendanceRecord>{};
    final recordsByDate = <String, List<AttendanceRecord>>{};
    for (final r in widget.records) {
      final dt = _parseKey(r.date);
      final dateKey = dt != null
          ? '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}'
          : r.date;

      if (r.employeeUuid.trim().isNotEmpty) {
        recordUuidMap['${r.employeeUuid.trim()}_$dateKey'] = r;
      }
      recordsByDate.putIfAbsent(dateKey, () => []).add(r);
    }

    final siteVisitUuidMap = <String, List<SiteVisitRecord>>{};
    final siteVisitsByDate = <String, List<SiteVisitRecord>>{};
    for (final v in widget.siteVisits ?? const <SiteVisitRecord>[]) {
      final dt = _parseKey(v.visitDate);
      final dateKey = dt != null
          ? '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}'
          : v.visitDate;
      if (v.employeeUuid.trim().isNotEmpty) {
        siteVisitUuidMap.putIfAbsent('${v.employeeUuid.trim()}_$dateKey', () => []).add(v);
      }
      siteVisitsByDate.putIfAbsent(dateKey, () => []).add(v);
    }

    final odUuidMap = <String, List<OnDutyAssignment>>{};
    final odByDate = <String, List<OnDutyAssignment>>{};
    for (final od in widget.onDutyAssignments ?? const <OnDutyAssignment>[]) {
      final dt = _parseKey(od.date);
      final dateKey = dt != null
          ? '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}'
          : od.date;
      if (od.employeeUuid.trim().isNotEmpty) {
        odUuidMap.putIfAbsent('${od.employeeUuid.trim()}_$dateKey', () => []).add(od);
      }
      odByDate.putIfAbsent(dateKey, () => []).add(od);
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
                                      child: _buildDayCell(
                                        emp,
                                        day,
                                        month,
                                        year,
                                        recordUuidMap,
                                        recordsByDate,
                                        siteVisitUuidMap,
                                        siteVisitsByDate,
                                        odUuidMap,
                                        odByDate,
                                      ),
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
    Map<String, AttendanceRecord> recordUuidMap,
    Map<String, List<AttendanceRecord>> recordsByDate,
    Map<String, List<SiteVisitRecord>> siteVisitUuidMap,
    Map<String, List<SiteVisitRecord>> siteVisitsByDate,
    Map<String, List<OnDutyAssignment>> odUuidMap,
    Map<String, List<OnDutyAssignment>> odByDate,
  ) {
    final date = DateTime(year, month, day);
    final dateStr = '${day.toString().padLeft(2, '0')}-${month.toString().padLeft(2, '0')}-$year';

    final empUuid = emp.employeeUuid.trim();

    // 0. Canonical match: employee_uuid, then prefix-safe fallback over date's records
    AttendanceRecord? record;
    if (empUuid.isNotEmpty) {
      record = recordUuidMap['${empUuid}_$dateStr'];
    }
    if (record == null) {
      for (final cand in recordsByDate[dateStr] ?? const <AttendanceRecord>[]) {
        if (AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: emp,
          candidateUuid: cand.employeeUuid,
          candidateCode: cand.employeeCode,
          candidateId: cand.employeeId,
          candidateName: cand.employeeName,
        )) {
          record = cand;
          break;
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
    final candidateVisits = <SiteVisitRecord>[
      if (empUuid.isNotEmpty) ...?siteVisitUuidMap['${empUuid}_$dateStr'],
      for (final v in siteVisitsByDate[dateStr] ?? const <SiteVisitRecord>[])
        if (AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: emp,
          candidateUuid: v.employeeUuid,
          candidateCode: v.employeeCode,
          candidateId: v.employeeId,
          candidateName: v.employeeName,
        ))
          v,
    ];
    for (final v in candidateVisits) {
      final vKey = v.id > 0 ? 'id_${v.id}' : '${v.siteName}_${v.visitTime}';
      if (seenVisitKeys.add(vKey)) dayVisits.add(v);
    }

    final dayOD = <OnDutyAssignment>[];
    final seenOdKeys = <String>{};
    final candidateOds = <OnDutyAssignment>[
      if (empUuid.isNotEmpty) ...?odUuidMap['${empUuid}_$dateStr'],
      for (final od in odByDate[dateStr] ?? const <OnDutyAssignment>[])
        if (AttendanceStatusHelper.matchesEmployeeIdentity(
          employee: emp,
          candidateUuid: od.employeeUuid,
          candidateCode: od.employeeCode ?? '',
          candidateId: od.employeeId,
          candidateName: od.employeeName,
        ))
          od,
    ];
    for (final od in candidateOds) {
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
