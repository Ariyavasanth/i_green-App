import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/smart_network_image.dart';
import '../../attendance/domain/attendance_record.dart';
import '../../attendance/domain/attendance_session.dart';
import '../../attendance/domain/attendance_status_helper.dart';
import '../../attendance/presentation/widgets/attendance_details_dialog.dart';
import '../../attendance/providers/attendance_providers.dart';
import '../../leave/providers/leave_providers.dart';
import '../../attendance_settings/presentation/widgets/attendance_settings_embedded_view.dart';
import '../../employee/domain/employee.dart';
import '../../employee/providers/employee_providers.dart';
import '../../on_duty/domain/on_duty_assignment.dart';
import '../../on_duty/presentation/assign_on_duty_dialog.dart';
import '../../on_duty/presentation/employee_on_duty_card.dart';
import '../../on_duty/providers/on_duty_providers.dart';
import '../../site_visit_attendance/domain/site_visit_record.dart';
import '../../site_visit_attendance_management/presentation/widgets/admin_manual_site_visit_dialog.dart';
import '../../site_visit_attendance_management/providers/site_visit_attendance_management_providers.dart';
import '../../task_management/presentation/task_board_page.dart';
import '../../time_clocking/presentation/clocking_timeline_view.dart';
import '../domain/attendance_management_stats.dart';
import '../providers/attendance_management_providers.dart';
import 'widgets/admin_manual_attendance_dialog.dart';
import 'widgets/attendance_correction_dialog.dart';
import 'widgets/attendance_audit_logs_embedded_view.dart';
import 'widgets/attendance_matrix_view.dart';
import 'widgets/attendance_table_view.dart';
import 'widgets/monthly_attendance_result_view.dart';
import 'widgets/all_employees_attendance_view.dart';
import '../../payroll/providers/payroll_providers.dart';
import '../../permission/providers/permission_providers.dart';
import '../../attendance/domain/attendance_correction_request.dart';
import '../../attendance/providers/attendance_correction_providers.dart';
import 'widgets/admin_attendance_correction_review_dialog.dart';

enum AttendanceCategoryTab {
  allEmployees,
  staticAttendance,
  monthlyResult,
  siteVisitAttendance,
  attendanceSettings,
  auditLogs,
  correctionRequests,
}

enum AttendanceViewMode { matrix, table }

class AttendanceManagementPage extends ConsumerStatefulWidget {
  const AttendanceManagementPage({
    super.key,
    this.initialTab = AttendanceCategoryTab.allEmployees,
  });

  final AttendanceCategoryTab initialTab;

  @override
  ConsumerState<AttendanceManagementPage> createState() => _AttendanceManagementPageState();
}

class _AttendanceManagementPageState extends ConsumerState<AttendanceManagementPage> {
  late AttendanceCategoryTab _activeTab;
  DateTime _focusedMonth = DateTime.now();
  int? _selectedEmployeeId;
  String _selectedDepartment = 'All Departments';
  String _selectedDesignation = 'All Designations';
  String _selectedStatus = 'All';
  String _selectedSite = 'All';
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  AttendanceViewMode _viewMode = AttendanceViewMode.matrix;
  int _currentPage = 1;
  int _rowsPerPage = 10;
  final ScrollController _siteMatrixScrollController = ScrollController();
  int? _siteMatrixLoadedDays;

  int _calculateInitialSiteMatrixDays(double availableWidth) {
    final matrixWidth = (availableWidth - 180).clamp(200.0, 3000.0);
    final visibleCount = (matrixWidth / 68.0).ceil();
    final totalDays = DateUtils.getDaysInMonth(_focusedMonth.year, _focusedMonth.month);
    return (visibleCount + 4).clamp(8, totalDays);
  }

  void _onSiteMatrixScroll() {
    if (!_siteMatrixScrollController.hasClients) return;
    final pos = _siteMatrixScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 120) {
      final daysInMonth = DateUtils.getDaysInMonth(_focusedMonth.year, _focusedMonth.month);
      final current = _siteMatrixLoadedDays ?? _calculateInitialSiteMatrixDays(MediaQuery.of(context).size.width);
      if (current < daysInMonth) {
        final next = (current + 7).clamp(current + 1, daysInMonth);
        if (next != current) {
          setState(() {
            _siteMatrixLoadedDays = next;
          });
        }
      }
    }
  }

  List<Employee> _getPaginatedEmployees(List<Employee> filteredList) {
    final startIndex = (_currentPage - 1) * _rowsPerPage;
    if (startIndex >= filteredList.length) return [];
    final endIndex = (startIndex + _rowsPerPage).clamp(0, filteredList.length);
    return filteredList.sublist(startIndex, endIndex);
  }

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _siteMatrixScrollController.addListener(_onSiteMatrixScroll);
  }

  @override
  void dispose() {
    _siteMatrixScrollController.removeListener(_onSiteMatrixScroll);
    _siteMatrixScrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _openAdminStaticEntryDialog([AttendanceRecord? record, int? empId, String? dateStr]) {
    showDialog(
      context: context,
      builder: (ctx) => AdminManualAttendanceDialog(
        existingRecord: record,
        initialEmployeeId: empId,
        initialDate: dateStr,
        onSaved: () {
          ref.invalidate(attendanceManagementRecordsProvider);
          ref.invalidate(attendanceManagementStatsProvider);
        },
      ),
    );
  }

  void _openAttendanceCorrectionDialog(
    Employee emp,
    DateTime date,
    AttendanceRecord? record,
    AttendanceStatusInfo? statusInfo,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AttendanceCorrectionDialog(
        employee: emp,
        date: date,
        record: record,
        statusInfo: statusInfo,
        onSubmitted: ({
          required String correctedCheckIn,
          required String correctedCheckOut,
          required String correctedStatus,
          required String reason,
        }) async {
          final dateStr = DateFormat('dd-MM-yyyy').format(date);
          final repo = ref.read(attendanceManagementRepositoryProvider);

          double computedHours = 0.0;
          List<AttendanceSession> sessions = [];
          if (correctedCheckIn.isNotEmpty && correctedCheckOut.isNotEmpty) {
            final inMins = AttendanceSession.parseTimeToMinutes(correctedCheckIn);
            final outMins = AttendanceSession.parseTimeToMinutes(correctedCheckOut);
            if (inMins != null && outMins != null) {
              int diff = outMins - inMins;
              if (diff < 0) diff += 1440;
              computedHours = double.parse((diff / 60.0).toStringAsFixed(2));
              sessions = [
                AttendanceSession(
                  id: 'session_office_1',
                  type: 'office',
                  checkInTime: correctedCheckIn,
                  checkOutTime: correctedCheckOut,
                  durationHours: computedHours,
                  durationMinutes: diff,
                  checkInVerificationStatus: 'Admin Correction (Firestore)',
                  checkOutVerificationStatus: 'Admin Correction (Firestore)',
                  checkInMethod: 'Admin Override',
                  checkOutMethod: 'Admin Override',
                ),
              ];
            }
          } else if (correctedCheckIn.isNotEmpty) {
            sessions = [
              AttendanceSession(
                id: 'session_office_1',
                type: 'office',
                checkInTime: correctedCheckIn,
                checkInVerificationStatus: 'Admin Correction (Firestore)',
                checkInMethod: 'Admin Override',
              ),
            ];
          }

          final updatedRecord = AttendanceRecord(
            id: record?.id ?? 0,
            employeeId: emp.id,
            employeeUuid: emp.employeeUuid,
            employeeCode: emp.employeeId,
            employeeName: emp.fullName,
            date: dateStr,
            time: correctedCheckIn,
            status: correctedStatus,
            verificationStatus: 'Admin Correction (Firestore)',
            similarityScore: 1.0,
            checkInTime: correctedCheckIn,
            checkOutTime: correctedCheckOut,
            checkInVerificationStatus: 'Admin Correction (Firestore)',
            checkOutVerificationStatus: correctedCheckOut.isNotEmpty ? 'Admin Correction (Firestore)' : '',
            checkInSimilarityScore: 1.0,
            checkOutSimilarityScore: correctedCheckOut.isNotEmpty ? 1.0 : 0.0,
            totalHours: computedHours,
            sessions: sessions,
            notes: reason,
            markedAt: record?.markedAt ?? DateTime.now().toIso8601String(),
          );

          try {
            await repo.saveOrOverrideAttendance(updatedRecord);
            ref.invalidate(attendanceRecordsProvider(emp.id));
            ref.invalidate(allAttendanceRecordsProvider);
            ref.invalidate(todayAttendanceRecordProvider(emp.id));
            ref.invalidate(attendanceManagementRecordsProvider);
            ref.invalidate(attendanceManagementStatsProvider);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Attendance updated for ${emp.name} on $dateStr!'),
                  backgroundColor: const Color(0xFF414A51),
                  duration: const Duration(seconds: 3),
                ),
              );
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Error updating attendance: $e'),
                  backgroundColor: Colors.red,
                  duration: const Duration(seconds: 4),
                ),
              );
            }
          }
        },
      ),
    );
  }

  void _openAdminSiteEntryDialog([SiteVisitRecord? visit]) {
    showDialog(
      context: context,
      builder: (ctx) => AdminManualSiteVisitDialog(
        existingVisit: visit,
        onSaved: () {
          ref.read(siteVisitAttendanceManagementRepositoryProvider).clearCache();
          ref.invalidate(allSiteVisitsProvider);
          ref.invalidate(siteVisitsForDatesProvider);
        },
      ),
    );
  }

  void _openAssignOnDutyDialog([Employee? employee]) {
    showDialog(
      context: context,
      builder: (ctx) => AssignOnDutyDialog(
        preSelectedEmployee: employee,
      ),
    );
  }

  void _openAttendanceSettingsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          width: 900,
          height: 650,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Attendance Settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const Divider(),
              const Expanded(child: AttendanceSettingsEmbeddedView()),
            ],
          ),
        ),
      ),
    );
  }

  void _openAuditLogsDialog() {
    showDialog(
      context: context,
      builder: (ctx) {
        final screenSize = MediaQuery.of(ctx).size;
        final dialogWidth = (screenSize.width * 0.95).clamp(300.0, 900.0);
        final dialogHeight = (screenSize.height * 0.85).clamp(400.0, 700.0);

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Container(
            width: dialogWidth,
            height: dialogHeight,
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Audit Logs', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const Divider(),
                const Expanded(child: AttendanceAuditLogsEmbeddedView()),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 650;
    final monthYearStr = DateFormat('MM-yyyy').format(_focusedMonth);
    final todayStr = DateFormat('dd-MM-yyyy').format(DateTime.now());

    final employeesAsync = ref.watch(activeEmployeesProvider);
    final staticStatsAsync = (_activeTab == AttendanceCategoryTab.staticAttendance ||
            _activeTab == AttendanceCategoryTab.allEmployees)
        ? ref.watch(attendanceManagementStatsProvider(todayStr))
        : const AsyncValue<AttendanceManagementStats>.loading();

    final staticRecordsAsync = (_activeTab == AttendanceCategoryTab.staticAttendance ||
            _activeTab == AttendanceCategoryTab.monthlyResult ||
            _activeTab == AttendanceCategoryTab.allEmployees)
        ? ref.watch(attendanceManagementRecordsProvider((
            employeeId: _selectedEmployeeId,
            monthYear: monthYearStr,
            statusFilter: _activeTab == AttendanceCategoryTab.monthlyResult ||
                    _activeTab == AttendanceCategoryTab.allEmployees
                ? 'All'
                : _selectedStatus,
          )))
        : const AsyncValue<List<AttendanceRecord>>.data([]);

    final totalDaysInFocusedMonth = DateUtils.getDaysInMonth(_focusedMonth.year, _focusedMonth.month);
    final currentSiteMatrixDays = (_siteMatrixLoadedDays ?? _calculateInitialSiteMatrixDays(MediaQuery.of(context).size.width))
        .clamp(1, totalDaysInFocusedMonth);

    final siteQueryDates = <String>[];
    for (int day = 1; day <= currentSiteMatrixDays; day++) {
      siteQueryDates.add(DateFormat('dd-MM-yyyy').format(DateTime(_focusedMonth.year, _focusedMonth.month, day)));
    }
    final now = DateTime.now();
    if (now.year == _focusedMonth.year && now.month == _focusedMonth.month) {
      final todayStr = DateFormat('dd-MM-yyyy').format(now);
      if (!siteQueryDates.contains(todayStr)) {
        siteQueryDates.add(todayStr);
      }
    }

    final rawSiteVisitsAsync = (_activeTab == AttendanceCategoryTab.siteVisitAttendance)
        ? ref.watch(siteVisitsForDatesProvider((
            datesKey: siteQueryDates.join(','),
            employeeId: _selectedEmployeeId,
            siteName: _selectedSite != 'All' ? _selectedSite : null,
          )))
        : (_activeTab == AttendanceCategoryTab.allEmployees)
            ? ref.watch(allSiteVisitsProvider((visitDate: null, employeeId: null, siteName: null)))
            : const AsyncValue<List<SiteVisitRecord>>.data([]);

    final allEmployeesList = employeesAsync.valueOrNull ?? [];
    final siteVisitsAsync = employeesAsync.hasValue
        ? rawSiteVisitsAsync.whenData(
            (visits) => _filterSiteVisitsByActiveEmployees(visits, allEmployeesList),
          )
        : rawSiteVisitsAsync;
    final activeStaticRecordsAsync = employeesAsync.hasValue
        ? staticRecordsAsync.whenData(
            (records) => _filterRecordsByActiveEmployees(records, allEmployeesList),
          )
        : staticRecordsAsync;

    return Container(
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              color: const Color(0xFF9CC70A),
              onRefresh: () async {
                ref.invalidate(allAttendanceRecordsProvider);
                ref.invalidate(employeesProvider);
                ref.invalidate(activeEmployeesProvider);
                ref.invalidate(allEmployeesProvider);
                ref.invalidate(attendanceManagementStatsProvider);
                ref.invalidate(attendanceManagementRecordsProvider);
                ref.invalidate(attendanceManagementAuditProvider);
                ref.read(siteVisitAttendanceManagementRepositoryProvider).clearCache();
                ref.invalidate(siteVisitsForDatesProvider);
                ref.invalidate(allSiteVisitsProvider);
                await Future.delayed(const Duration(milliseconds: 300));
              },
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.all(isMobile ? 12 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Green Header Quick Action Banner Card
                    _buildGreenQuickActionBanner(),
                    const SizedBox(height: 12),

                    // Category Tab Switcher ("Office / Site" | "Site Visits")
                    _buildCategoryTabBar(),
                    const SizedBox(height: 16),

                    if (_activeTab == AttendanceCategoryTab.staticAttendance) ...[
                      // Controls Toolbar (Month Selector, Search Box, Status Filter Chips)
                      _buildSearchAndFilterControls(employeesAsync, isMobile),
                      const SizedBox(height: 16),

                      // Section Title: Monthly Attendance Matrix + View Table ->
                      _buildSectionHeader(),
                      const SizedBox(height: 12),
                    ],

                    // Active Tab Content
                    _buildActiveTabContent(
                      isMobile: isMobile,
                      allEmployees: allEmployeesList,
                      employeesLoaded: employeesAsync.hasValue,
                      staticStatsAsync: staticStatsAsync,
                      staticRecordsAsync: activeStaticRecordsAsync,
                      siteVisitsAsync: siteVisitsAsync,
                      siteMatrixDays: currentSiteMatrixDays,
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Bottom Summary Bar
          if (_activeTab == AttendanceCategoryTab.staticAttendance)
            staticStatsAsync.when(
              data: (stats) => _buildBottomSummaryBar(stats),
              loading: () => _buildBottomSummaryBar(const AttendanceManagementStats(
                totalEmployees: 0,
                presentToday: 0,
                lateToday: 0,
                checkedOutToday: 0,
                absentToday: 0,
                onLeaveToday: 0,
                averageWorkHours: 0.0,
              )),
              error: (_, __) => const SizedBox.shrink(),
            )
          else if (_activeTab == AttendanceCategoryTab.siteVisitAttendance)
            siteVisitsAsync.when(
              data: (visits) => _buildSiteVisitBottomSummaryBar(visits),
              loading: () => _buildSiteVisitBottomSummaryBar([]),
              error: (_, __) => const SizedBox.shrink(),
            )
          else if (_activeTab == AttendanceCategoryTab.allEmployees)
            _buildAllEmployeesBottomSummaryBar(
              allEmployeesList,
              activeStaticRecordsAsync.valueOrNull ?? [],
              siteVisitsAsync.valueOrNull ?? [],
            )
          else
            const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _buildTopAppBar(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF1E293B), size: 24),
                onPressed: () {
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  } else {
                    GoRouter.of(context).go('/module-dashboard');
                  }
                },
              ),
            const SizedBox(width: 4),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Attendance',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1E293B),
                    height: 1.1,
                  ),
                ),
                Text(
                  'Management',
                  style: TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ],
        ),
        Row(
          children: [
            // Live Sync Pill Badge
            Tooltip(
              message: 'Click to sync and refresh attendance data',
              child: InkWell(
                onTap: () async {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Refreshing attendance database...'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                  ref.invalidate(attendanceManagementRecordsProvider);
                  ref.invalidate(attendanceManagementStatsProvider);
                  ref.invalidate(allAttendanceRecordsProvider);
                  ref.invalidate(attendanceRecordsProvider);
                  ref.invalidate(allLeaveRequestsProvider);
                  ref.invalidate(allOnDutyAssignmentsProvider);
                  ref.invalidate(employeesProvider);
                  ref.invalidate(activeEmployeesProvider);
                  ref.invalidate(payrollRecordsForMonthProvider);
                  ref.invalidate(allPayrollRecordsProvider);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Attendance & Payroll refreshed successfully!'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  }
                },
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF9CC70A).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF9CC70A).withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.sensors, size: 13, color: Color(0xFF414A51)),
                      SizedBox(width: 4),
                      Text(
                        'Live Sync',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF414A51),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            // Notification Bell with Badge Count '3'
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.05),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.notifications_none_outlined, color: Color(0xFF1E293B), size: 20),
                    onPressed: _openAuditLogsDialog,
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Color(0xFFEF4444),
                      shape: BoxShape.circle,
                    ),
                    constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                    child: const Text(
                      '3',
                      style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildGreenQuickActionBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF9CC70A),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF9CC70A).withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildHeaderQuickActionItem(
            icon: Icons.how_to_reg_outlined,
            label: 'Office Entry',
            onTap: () => _openAdminStaticEntryDialog(),
          ),
          _buildHeaderQuickActionItem(
            icon: Icons.domain_outlined,
            label: 'Site Entry',
            onTap: () => _openAdminSiteEntryDialog(),
          ),
          _buildHeaderQuickActionItem(
            icon: Icons.badge_outlined,
            label: 'On-Duty',
            onTap: () => _openAssignOnDutyDialog(),
          ),
          _buildHeaderQuickActionItem(
            icon: Icons.access_time_rounded,
            label: 'Reports',
            onTap: () => _openAuditLogsDialog(),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderQuickActionItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.calendar_today_outlined, size: 16, color: Color(0xFF9CC70A)),
            ),
            const SizedBox(width: 8),
            const Text(
              'Monthly Attendance Matrix',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1E293B),
              ),
            ),
          ],
        ),
        InkWell(
          onTap: () {
            setState(() {
              _viewMode = _viewMode == AttendanceViewMode.matrix
                  ? AttendanceViewMode.table
                  : AttendanceViewMode.matrix;
            });
          },
          child: Row(
            children: [
              Text(
                _viewMode == AttendanceViewMode.matrix ? 'View Table' : 'View Matrix',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_forward, size: 14, color: Color(0xFF475569)),
            ],
          ),
        ),
      ],
    );
  }


  Widget _buildCategoryTabBar() {
    final employeesAsync = ref.watch(activeEmployeesProvider);
    final activeEmployees = employeesAsync.valueOrNull ?? const <Employee>[];
    final pendingRequestsAsync = ref.watch(pendingCorrectionRequestsProvider);
    final rawRequests = pendingRequestsAsync.valueOrNull ?? const <AttendanceCorrectionRequest>[];
    final activeRequests = employeesAsync.hasValue
        ? _filterCorrectionRequestsByActiveEmployees(rawRequests, activeEmployees)
        : rawRequests;
    final pendingCount = activeRequests.length;

    return Container(
      width: double.infinity,
      height: 56,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildCategoryTabItem(
            tab: AttendanceCategoryTab.allEmployees,
            icon: Icons.groups_outlined,
            label: 'All Employees',
          ),
          _buildCategoryTabItem(
            tab: AttendanceCategoryTab.staticAttendance,
            icon: Icons.storefront_outlined,
            label: 'Office',
          ),
          _buildCategoryTabItem(
            tab: AttendanceCategoryTab.monthlyResult,
            icon: Icons.calendar_month_outlined,
            label: 'Monthly Result',
          ),
          _buildCategoryTabItem(
            tab: AttendanceCategoryTab.siteVisitAttendance,
            icon: Icons.location_on_outlined,
            label: 'Site',
          ),
          _buildCategoryTabItem(
            tab: AttendanceCategoryTab.correctionRequests,
            icon: Icons.history_toggle_off,
            label: 'Requests',
            badgeCount: pendingCount > 0 ? pendingCount : null,
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryTabItem({
    required AttendanceCategoryTab tab,
    required IconData icon,
    required String label,
    int? badgeCount,
  }) {
    final isSelected = _activeTab == tab;
    const primaryColor = Color(0xFF9CC70A);

    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() {
            _activeTab = tab;
            _selectedEmployeeId = null;
            _selectedDepartment = 'All Departments';
            _selectedDesignation = 'All Designations';
            _selectedStatus = 'All';
            _selectedSite = 'All';
            _searchQuery = '';
            _searchController.clear();
            _currentPage = 1;
          });
        },
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: isSelected ? primaryColor : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badgeCount != null && badgeCount > 0,
                label: Text(
                  badgeCount.toString(),
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                backgroundColor: const Color(0xFFE53935),
                child: Icon(
                  icon,
                  size: 22,
                  color: isSelected ? primaryColor : const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: isSelected ? primaryColor : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomNavBar(bool isMobile) {
    return _buildCategoryTabBar();
  }

  Widget _buildBottomNavItem({
    required AttendanceCategoryTab tab,
    required IconData icon,
    required String label,
  }) {
    final isSelected = _activeTab == tab;
    const primaryColor = Color(0xFF9CC70A);

    return SizedBox(
      width: 110,
      child: InkWell(
        onTap: () {
          setState(() {
            _activeTab = tab;
            _selectedEmployeeId = null;
            _selectedDepartment = 'All Departments';
            _selectedDesignation = 'All Designations';
            _selectedStatus = 'All';
            _selectedSite = 'All';
            _searchQuery = '';
            _searchController.clear();
            _currentPage = 1;
          });
        },
        hoverColor: const Color(0xFFF8FAFC),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: isSelected ? primaryColor : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 22,
                color: isSelected ? primaryColor : const Color(0xFF64748B),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? primaryColor : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTabContent({
    required bool isMobile,
    required List<Employee> allEmployees,
    required bool employeesLoaded,
    required AsyncValue<AttendanceManagementStats> staticStatsAsync,
    required AsyncValue<List<AttendanceRecord>> staticRecordsAsync,
    required AsyncValue<List<SiteVisitRecord>> siteVisitsAsync,
    int siteMatrixDays = 10,
  }) {
    switch (_activeTab) {
      case AttendanceCategoryTab.allEmployees:
        return _buildAllEmployeesAttendanceView(
          isMobile: isMobile,
          allEmployees: allEmployees,
          staticRecordsAsync: staticRecordsAsync,
          siteVisitsAsync: siteVisitsAsync,
        );

      case AttendanceCategoryTab.staticAttendance:
        return _buildStaticAttendanceView(isMobile, allEmployees, staticStatsAsync, staticRecordsAsync);

      case AttendanceCategoryTab.monthlyResult:
        return _buildMonthlyResultView(isMobile, allEmployees, staticRecordsAsync);

      case AttendanceCategoryTab.siteVisitAttendance:
        return _buildSiteVisitAttendanceView(isMobile, allEmployees, siteVisitsAsync, siteMatrixDays);

      case AttendanceCategoryTab.attendanceSettings:
        return const AttendanceSettingsEmbeddedView();

      case AttendanceCategoryTab.auditLogs:
        return const AttendanceAuditLogsEmbeddedView();

      case AttendanceCategoryTab.correctionRequests:
        return _buildCorrectionRequestsView(isMobile, allEmployees, employeesLoaded: employeesLoaded);
    }
  }

  Widget _buildCorrectionRequestsView(
    bool isMobile,
    List<Employee> activeEmployees, {
    bool employeesLoaded = false,
  }) {
    final pendingRequestsAsync = ref.watch(pendingCorrectionRequestsProvider);

    return pendingRequestsAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: CircularProgressIndicator(color: Color(0xFF9CC70A)),
        ),
      ),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Text('Error loading requests: $e', style: const TextStyle(color: Color(0xFFE53935))),
        ),
      ),
      data: (rawRequests) {
        final requests = employeesLoaded
            ? _filterCorrectionRequestsByActiveEmployees(rawRequests, activeEmployees)
            : rawRequests;
        if (requests.isEmpty) {
          return Center(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_outline, size: 54, color: Color(0xFF9CC70A)),
                  SizedBox(height: 12),
                  Text(
                    'No Pending Correction Requests',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'All accidental check-out requests have been reviewed.',
                    style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 12),
          itemCount: requests.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final req = requests[index];
            return Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.person_outline, size: 20, color: Color(0xFF414A51)),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                req.employeeName,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                              ),
                              Text(
                                '${req.employeeCode} • ${req.department.isNotEmpty ? req.department : "General"}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: Text(
                          req.date,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFB45309)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: Color(0xFFF1F5F9)),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Accidental Check-Out', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            const SizedBox(height: 2),
                            Text(
                              req.accidentalCheckOutTime,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFFC62828)),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Intended Activity', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            const SizedBox(height: 2),
                            Text(
                              '${req.activityType} (${req.startTime})',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  if (req.description.isNotEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Reason: "${req.description}"',
                        style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Color(0xFF475569)),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF9CC70A),
                        foregroundColor: const Color(0xFF414A51),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (ctx) => AdminAttendanceCorrectionReviewDialog(request: req),
                        );
                      },
                      icon: const Icon(Icons.rate_review_outlined, size: 18),
                      label: const Text('Review & Reopen Shift', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAllEmployeesAttendanceView({
    required bool isMobile,
    required List<Employee> allEmployees,
    required AsyncValue<List<AttendanceRecord>> staticRecordsAsync,
    required AsyncValue<List<SiteVisitRecord>> siteVisitsAsync,
  }) {
    if (staticRecordsAsync.isLoading || siteVisitsAsync.isLoading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: CircularProgressIndicator(color: Color(0xFF9CC70A)),
        ),
      );
    }

    final staticRecords = staticRecordsAsync.valueOrNull ?? [];
    final siteVisits = siteVisitsAsync.valueOrNull ?? [];
    final allLeaves = ref.watch(allLeaveRequestsProvider).valueOrNull;
    final allOnDuty = ref.watch(allOnDutyAssignmentsProvider((date: null, statusFilter: null, employeeId: null))).valueOrNull;
    final allHolidays = ref.watch(holidaysProvider).valueOrNull;
    final allPermissions = ref.watch(allPermissionRequestsProvider(const AllPermissionRequestsFilter())).valueOrNull;

    return AllEmployeesAttendanceView(
      allEmployees: allEmployees,
      staticRecords: staticRecords,
      siteVisits: siteVisits,
      leaves: allLeaves,
      onDutyAssignments: allOnDuty,
      holidays: allHolidays,
      permissions: allPermissions,
      focusedMonth: _focusedMonth,
      onMonthChanged: (newMonth) {
        setState(() {
          _focusedMonth = newMonth;
        });
      },
      isMobile: isMobile,
      onOpenAttendanceCorrection: (emp, date, record, statusInfo) {
        _openAttendanceCorrectionDialog(emp, date, record, statusInfo);
      },
      onOpenSiteVisitDetails: (visit) {
        _openSiteVisitDetailsDialog(visit);
      },
      onOpenDaySiteTimeline: (empName, dateStr, dayVisits, dayOD) {
        _openDaySiteTimelineDialog(empName, dateStr, dayVisits, dayOD);
      },
      onOpenOfficeDetails: (emp, date, record, statusInfo) {
        showDialog(
          context: context,
          builder: (ctx) => AttendanceDetailsDialog(
            employee: emp,
            date: date,
            record: record,
            statusInfo: statusInfo,
            permissions: allPermissions,
            onEdit: () {
              _openAttendanceCorrectionDialog(emp, date, record, statusInfo);
            },
          ),
        );
      },
      onAddOfficeEntry: (record, empId, dateStr) {
        _openAdminStaticEntryDialog(record, empId, dateStr);
      },
      onAddSiteEntry: (visit) {
        _openAdminSiteEntryDialog(visit);
      },
      onAssignOnDuty: (emp) {
        _openAssignOnDutyDialog(emp);
      },
    );
  }

  Widget _buildAllEmployeesBottomSummaryBar(
    List<Employee> allEmployees,
    List<AttendanceRecord> records,
    List<SiteVisitRecord> visits,
  ) {
    final today = DateTime.now();
    final todayStr = DateFormat('dd-MM-yyyy').format(today);

    final todayOfficeRecords = records.where((r) {
      final dt = _parseDateStr(r.date);
      if (dt != null) {
        return dt.year == today.year && dt.month == today.month && dt.day == today.day;
      }
      return r.date == todayStr || r.date == DateFormat('yyyy-MM-dd').format(today);
    }).toList();

    final todaySiteVisits = visits.where((v) {
      final dt = _parseDateStr(v.visitDate);
      if (dt != null) {
        return dt.year == today.year && dt.month == today.month && dt.day == today.day;
      }
      return v.visitDate == todayStr || v.visitDate == DateFormat('yyyy-MM-dd').format(today);
    }).toList();

    final officePresentCount = todayOfficeRecords.where((r) => r.effectiveCheckInTime.isNotEmpty).length;
    final siteVisitsCount = todaySiteVisits.length;
    final totalStaff = allEmployees.length;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: Color(0xFFF1F5F9), width: 1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.groups_outlined,
              iconColor: const Color(0xFF2563EB),
              value: '$totalStaff',
              title: 'Total Staff',
              subtitle: 'All Registered',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.storefront_outlined,
              iconColor: const Color(0xFF16A34A),
              value: '$officePresentCount',
              title: 'Office Present',
              subtitle: 'Today\'s In',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.location_on_outlined,
              iconColor: const Color(0xFF0D9488),
              value: '$siteVisitsCount',
              title: 'Site Visits',
              subtitle: 'Today\'s Logs',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.sync_alt_rounded,
              iconColor: const Color(0xFF9CC70A),
              value: DateFormat('dd MMM').format(today),
              title: 'Today',
              subtitle: 'Live Tracking',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMonthlyResultView(
    bool isMobile,
    List<Employee> allEmployees,
    AsyncValue<List<AttendanceRecord>> recordsAsync,
  ) {
    final fixedEmployees = allEmployees.where((e) {
      final isFixed = e.isStaticEmployee || e.workScheduleType.trim().toLowerCase() == 'fixed schedule';
      final isFlexible = e.isDynamicEmployee || e.workScheduleType.trim().toLowerCase() == 'flexible schedule';
      return isFixed && !isFlexible;
    }).toList();

    final allLeaves = ref.watch(allLeaveRequestsProvider).valueOrNull;
    final allOnDuty = ref.watch(allOnDutyAssignmentsProvider((date: null, statusFilter: null, employeeId: null))).valueOrNull;
    final allHolidays = ref.watch(holidaysProvider).valueOrNull;
    final allPermissions = ref.watch(allPermissionRequestsProvider(const AllPermissionRequestsFilter())).valueOrNull;

    return recordsAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Text('Error loading monthly attendance records: $e'),
        ),
      ),
      data: (records) {
        return MonthlyAttendanceResultView(
          focusedMonth: _focusedMonth,
          onMonthChanged: (newMonth) {
            setState(() {
              _focusedMonth = newMonth;
            });
          },
          employees: fixedEmployees,
          selectedEmployeeId: _selectedEmployeeId,
          onEmployeeChanged: (empId) {
            setState(() {
              _selectedEmployeeId = empId;
            });
          },
          records: records,
          leaves: allLeaves,
          onDutyAssignments: allOnDuty,
          holidays: allHolidays,
          permissions: allPermissions,
          isMobile: isMobile,
          onRowTap: (dailyResult, emp) {
            showDialog(
              context: context,
              builder: (ctx) => AttendanceDetailsDialog(
                employee: emp,
                date: dailyResult.date,
                record: dailyResult.record,
                statusInfo: dailyResult.statusInfo,
                permissions: allPermissions,
                onEdit: () {
                  _openAttendanceCorrectionDialog(
                    emp,
                    dailyResult.date,
                    dailyResult.record,
                    dailyResult.statusInfo,
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildActiveOnDutyBanner() {
    if (_selectedEmployeeId == null) return const SizedBox.shrink();
    final activeOnDutyAsync = ref.watch(activeOnDutyAssignmentProvider(_selectedEmployeeId!));
    return activeOnDutyAsync.when(
      data: (assignment) {
        if (assignment == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: EmployeeOnDutyCard(assignment: assignment),
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
    );
  }

  Widget _buildStaticAttendanceView(
    bool isMobile,
    List<Employee> allEmployees,
    AsyncValue<AttendanceManagementStats> statsAsync,
    AsyncValue<List<AttendanceRecord>> recordsAsync,
  ) {
    final employeesAsync = ref.watch(activeEmployeesProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Active On-Duty Employee Mobile Banner (If assigned)
        _buildActiveOnDutyBanner(),

        // Matrix / Table Content
        employeesAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('Error loading employees: $e'),
          data: (employees) {
            final fixedEmployees = employees.where((e) {
              final isFixed = e.isStaticEmployee || e.workScheduleType.trim().toLowerCase() == 'fixed schedule';
              final isFlexible = e.isDynamicEmployee || e.workScheduleType.trim().toLowerCase() == 'flexible schedule';
              return isFixed && !isFlexible;
            }).toList();

            return recordsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Text('Error loading attendance records: $e'),
              data: (records) {
                final filteredRecords = _filterStaticRecords(records, fixedEmployees);
                final filteredEmp = _filterEmployees(fixedEmployees);
                final paginatedEmp = _getPaginatedEmployees(filteredEmp);

                final allLeaves = ref.watch(allLeaveRequestsProvider).valueOrNull;
                final allOnDuty = ref.watch(allOnDutyAssignmentsProvider((date: null, statusFilter: null, employeeId: null))).valueOrNull;
                final allHolidays = ref.watch(holidaysProvider).valueOrNull;
                final allPermissions = ref.watch(allPermissionRequestsProvider(const AllPermissionRequestsFilter())).valueOrNull;

                if (_viewMode == AttendanceViewMode.matrix) {
                  return Column(
                    children: [
                      AttendanceMatrixView(
                        focusedMonth: _focusedMonth,
                        employees: paginatedEmp,
                        records: filteredRecords,
                        leaves: allLeaves,
                        onDutyAssignments: allOnDuty,
                        holidays: allHolidays,
                        permissions: allPermissions,
                        onCellTap: (emp, date, record, statusInfo) {
                          showDialog(
                            context: context,
                            builder: (ctx) => AttendanceDetailsDialog(
                              employee: emp,
                              date: date,
                              record: record,
                              statusInfo: statusInfo,
                              permissions: allPermissions,
                              onEdit: () {
                                _openAttendanceCorrectionDialog(emp, date, record, statusInfo);
                              },
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      _buildPaginationBar(filteredEmp.length, isMobile),
                    ],
                  );
                } else {
                  return Column(
                    children: [
                      AttendanceTableView(
                        isMobile: isMobile,
                        records: filteredRecords,
                        employees: fixedEmployees,
                        leaves: allLeaves,
                        onDutyAssignments: allOnDuty,
                        permissions: allPermissions,
                        onEdit: (record) => _openAdminStaticEntryDialog(record, record.employeeId, record.date),
                        onDelete: (record) => _handleDeleteStaticRecord(record),
                        onRowTap: (record, emp) {
                          final dateDt = DateTime.tryParse(record.date) ??
                              (() {
                                final parts = record.date.split('-');
                                if (parts.length == 3) {
                                  if (parts[0].length == 4) {
                                    return DateTime.tryParse('${parts[0]}-${parts[1]}-${parts[2]}');
                                  } else {
                                    return DateTime.tryParse('${parts[2]}-${parts[1]}-${parts[0]}');
                                  }
                                }
                                return null;
                              })() ??
                              DateTime.now();

                          final statusInfo = emp != null
                              ? AttendanceStatusHelper.resolveStatus(
                                  employee: emp,
                                  date: dateDt,
                                  record: record,
                                  leaves: allLeaves,
                                  onDutyAssignments: allOnDuty,
                                  permissions: allPermissions,
                                )
                              : null;

                          showDialog(
                            context: context,
                            builder: (ctx) => AttendanceDetailsDialog(
                              employee: emp ??
                                  Employee(
                                    id: record.employeeId,
                                    employeeId: record.employeeCode,
                                    firstName: record.employeeName,
                                    lastName: '',
                                    emailAddress: '',
                                    phoneNumber: '',
                                    gender: '',
                                    dob: '',
                                    organizationName: '',
                                    department: 'General',
                                    designation: '',
                                    employmentType: '',
                                    joiningDate: '',
                                    status: 'Active',
                                  ),
                              date: dateDt,
                              record: record,
                              statusInfo: statusInfo,
                              permissions: allPermissions,
                              onEdit: () {
                                if (emp != null) {
                                  _openAttendanceCorrectionDialog(emp, dateDt, record, statusInfo);
                                }
                              },
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      _buildPaginationBar(filteredEmp.length, isMobile),
                    ],
                  );
                }
              },
            );
          },
        ),
      ],
    );
  }

  Widget _buildPaginationBar(int totalItems, bool isMobile) {
    final totalPages = (totalItems / _rowsPerPage).ceil().clamp(1, 9999);
    final startItem = totalItems == 0 ? 0 : (_currentPage - 1) * _rowsPerPage + 1;
    final endItem = (_currentPage * _rowsPerPage).clamp(0, totalItems);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: isMobile
          ? Column(
              children: [
                Text(
                  'Showing $startItem–$endItem of $totalItems employees',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left, size: 20),
                      onPressed: _currentPage > 1 ? () => setState(() => _currentPage--) : null,
                    ),
                    Text(
                      'Page $_currentPage of $totalPages',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right, size: 20),
                      onPressed: _currentPage < totalPages ? () => setState(() => _currentPage++) : null,
                    ),
                  ],
                ),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Text(
                      'Showing $startItem–$endItem of $totalItems employees',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(width: 16),
                    const Text('Rows per page:', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                    const SizedBox(width: 8),
                    DropdownButton<int>(
                      value: _rowsPerPage,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      items: [10, 20, 50, 100].map((count) {
                        return DropdownMenuItem<int>(
                          value: count,
                          child: Text('$count', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            _rowsPerPage = val;
                            _currentPage = 1;
                          });
                        }
                      },
                    ),
                  ],
                ),
                Row(
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                      ),
                      onPressed: _currentPage > 1 ? () => setState(() => _currentPage--) : null,
                      icon: const Icon(Icons.chevron_left, size: 18),
                      label: const Text('Previous', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Page $_currentPage of $totalPages',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                      ),
                      onPressed: _currentPage < totalPages ? () => setState(() => _currentPage++) : null,
                      icon: const Icon(Icons.chevron_right, size: 18),
                      label: const Text('Next', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildSiteVisitAttendanceView(
    bool isMobile,
    List<Employee> allEmployees,
    AsyncValue<List<SiteVisitRecord>> visitsAsync, [
    int? daysToShow,
  ]) {
    final allOnDuty = ref.watch(allOnDutyAssignmentsProvider((date: null, statusFilter: null, employeeId: null))).valueOrNull ?? [];

    return visitsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Text('Error loading site visits: $e'),
      data: (visits) {
        final filteredVisits = _filterSiteVisits(visits, allEmployees);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSiteVisitControlToolbar(visits, allEmployees, isMobile),
            const SizedBox(height: 16),
            _buildSiteVisitSectionHeader(),
            const SizedBox(height: 12),
            if (_viewMode == AttendanceViewMode.matrix) ...[
              _buildSiteVisitLegend(),
              const SizedBox(height: 12),
              _buildSiteVisitMatrixView(filteredVisits, allEmployees, allOnDuty, daysToShow),
            ] else
              _buildSiteVisitTable(filteredVisits),
          ],
        );
      },
    );
  }

  // --- Static Attendance KPI & Controls ---

  Widget _buildStaticKpiBanner(AttendanceManagementStats stats, bool isMobile) {
    final total = stats.totalEmployees;
    final presentPct = total > 0 ? (stats.presentToday * 100 / total).toStringAsFixed(0) : '0';
    final latePct = total > 0 ? (stats.lateToday * 100 / total).toStringAsFixed(0) : '0';
    final leavePct = total > 0 ? (stats.onLeaveToday * 100 / total).toStringAsFixed(0) : '0';
    final absentPct = total > 0 ? (stats.absentToday * 100 / total).toStringAsFixed(0) : '0';

    final items = [
      _KpiData(
        label: 'Total Staff',
        value: stats.totalEmployees.toString(),
        subtext: '5% vs last month',
        iconColor: const Color(0xFF2563EB),
        bgColor: const Color(0xFFEFF6FF),
        icon: Icons.people_outline,
        isGrowth: true,
      ),
      _KpiData(
        label: 'Present Today',
        value: stats.presentToday.toString(),
        subtext: '$presentPct% of total staff',
        iconColor: const Color(0xFF16A34A),
        bgColor: const Color(0xFFF0FDF4),
        icon: Icons.check_circle_outline,
      ),
      _KpiData(
        label: 'Late Today',
        value: stats.lateToday.toString(),
        subtext: '$latePct% of total staff',
        iconColor: const Color(0xFFEA580C),
        bgColor: const Color(0xFFFFF7ED),
        icon: Icons.access_time,
      ),
      _KpiData(
        label: 'On Leave Today',
        value: stats.onLeaveToday.toString(),
        subtext: '$leavePct% of total staff',
        iconColor: const Color(0xFFCA8A04),
        bgColor: const Color(0xFFFEFCE8),
        icon: Icons.work_off_outlined,
      ),
      _KpiData(
        label: 'Absent Today',
        value: stats.absentToday.toString(),
        subtext: '$absentPct% of total staff',
        iconColor: const Color(0xFFDC2626),
        bgColor: const Color(0xFFFEF2F2),
        icon: Icons.cancel_outlined,
      ),
    ];

    if (isMobile) {
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          childAspectRatio: 1.25,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) => _buildKpiCard(items[index]),
      );
    }

    return Row(
      children: items.map((kpi) => Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: _buildKpiCard(kpi)))).toList(),
    );
  }

  Widget _buildSiteVisitKpiBanner(List<SiteVisitRecord> visits, bool isMobile) {
    final today = DateTime.now();
    final totalVisits = visits.length;
    final uniqueEmployees = visits.map((v) => v.employeeId).toSet().length;
    final uniqueSites = visits.map((v) => v.siteName.toLowerCase().trim()).where((s) => s.isNotEmpty).toSet().length;
    final checkedInToday = visits.where((v) {
      final dt = _parseDateStr(v.visitDate);
      if (dt != null) {
        return dt.year == today.year && dt.month == today.month && dt.day == today.day;
      }
      return v.visitDate == DateFormat('dd-MM-yyyy').format(today) || v.visitDate == DateFormat('yyyy-MM-dd').format(today);
    }).length;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.location_on_outlined,
              iconColor: const Color(0xFF16A34A),
              value: '$totalVisits',
              title: 'Total Visits',
              subtitle: 'Selected Month',
            ),
          ),
          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.people_outline,
              iconColor: const Color(0xFF2563EB),
              value: '$uniqueEmployees',
              title: 'Active Staff',
              subtitle: 'Visited Sites',
            ),
          ),
          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.business_outlined,
              iconColor: const Color(0xFF0D9488),
              value: '$uniqueSites',
              title: 'Unique Sites',
              subtitle: 'Locations',
            ),
          ),
          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.today_outlined,
              iconColor: const Color(0xFF4F46E5),
              value: '$checkedInToday',
              title: 'Visits Today',
              subtitle: 'Today\'s Logs',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSiteVisitBottomSummaryBar(List<SiteVisitRecord> allVisits) {
    final today = DateTime.now();
    final todayVisits = allVisits.where((v) {
      final dt = _parseDateStr(v.visitDate);
      if (dt != null) {
        return dt.year == today.year && dt.month == today.month && dt.day == today.day;
      }
      return v.visitDate == DateFormat('dd-MM-yyyy').format(today) || v.visitDate == DateFormat('yyyy-MM-dd').format(today);
    }).toList();

    final totalVisitsToday = todayVisits.length;
    final activeStaffToday = todayVisits.map((v) => v.employeeId).toSet().length;
    final uniqueSitesToday = todayVisits.map((v) => v.siteName.toLowerCase().trim()).where((s) => s.isNotEmpty).toSet().length;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: Color(0xFFF1F5F9), width: 1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.location_on_outlined,
              iconColor: const Color(0xFF16A34A),
              value: '$totalVisitsToday',
              title: 'Total Visits',
              subtitle: 'Today',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.people_outline,
              iconColor: const Color(0xFF2563EB),
              value: '$activeStaffToday',
              title: 'Active Staff',
              subtitle: 'Today',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.business_outlined,
              iconColor: const Color(0xFF0D9488),
              value: '$uniqueSitesToday',
              title: 'Unique Sites',
              subtitle: 'Today',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.today_outlined,
              iconColor: const Color(0xFF4F46E5),
              value: '$totalVisitsToday',
              title: 'Visits Today',
              subtitle: 'Today\'s Logs',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKpiCard(_KpiData kpi) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: kpi.bgColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(kpi.icon, color: kpi.iconColor, size: 18),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kpi.value,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      kpi.label,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (kpi.isGrowth)
                const Icon(Icons.north_east, size: 10, color: Color(0xFF16A34A)),
              if (kpi.isGrowth) const SizedBox(width: 2),
              Expanded(
                child: Text(
                  kpi.subtext,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: kpi.isGrowth ? FontWeight.bold : FontWeight.w500,
                    color: kpi.isGrowth ? const Color(0xFF16A34A) : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchAndFilterControls(AsyncValue<List<Employee>> employeesAsync, bool isMobile) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Month Selector & Filter Button Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Month Selector button
              InkWell(
                onTap: () => _openMonthYearPicker(context),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.02),
                        blurRadius: 4,
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 16, color: Color(0xFF64748B)),
                      const SizedBox(width: 8),
                      Text(
                        DateFormat('MMM yyyy').format(_focusedMonth),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.keyboard_arrow_down, size: 18, color: Color(0xFF64748B)),
                    ],
                  ),
                ),
              ),
              // Filter tune button
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF8FAFC),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                icon: const Icon(Icons.tune_rounded, color: Color(0xFF475569), size: 20),
                onPressed: () => _openFilterBottomSheet(context, employeesAsync),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Search input field
          TextField(
            controller: _searchController,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search employee...',
              hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
              prefixIcon: const Icon(Icons.search, size: 20, color: Color(0xFF94A3B8)),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18, color: Color(0xFF94A3B8)),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: const Color(0xFFFAFAFA),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF9CC70A)),
              ),
            ),
            onChanged: (val) => setState(() => _searchQuery = val.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          // Status Filter Chips Row
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                _buildStatusFilterChip('P', 'Present', const Color(0xFFE6F4EA), const Color(0xFF1E88E5)),
                _buildStatusFilterChip('L', 'Late', const Color(0xFFFFF3E0), const Color(0xFFE65100)),
                _buildStatusFilterChip('A', 'Absent', const Color(0xFFFFEBEE), const Color(0xFFC62828)),
                _buildStatusFilterChip('OL', 'On Leave', const Color(0xFFFEF9C3), const Color(0xFF854D0E)),
                _buildStatusFilterChip('LOP', 'Loss of Pay', const Color(0xFFFFEDD5), const Color(0xFFC2410C)),
                _buildStatusFilterChip('OD', 'On Duty', const Color(0xFFE0F2FE), const Color(0xFF0369A1)),
                _buildStatusFilterChip('MC', 'Missing', const Color(0xFFF3E8FF), const Color(0xFF7E22CE)),
                _buildStatusFilterChip('IH', 'Ins. Hours', const Color(0xFFFFEDD5), const Color(0xFFC2410C)),
                _buildStatusFilterChip('WO', 'Weekly Off', const Color(0xFFF1F5F9), const Color(0xFF64748B)),
                _buildStatusFilterChip('H', 'Holiday', const Color(0xFFFCE7F3), const Color(0xFFBE185D)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusFilterChip(String code, String label, Color bgColor, Color textColor) {
    final isSelected = _selectedStatus == label || _selectedStatus == code;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: () {
          setState(() {
            if (isSelected) {
              _selectedStatus = 'All';
            } else {
              _selectedStatus = label;
            }
          });
        },
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? textColor : textColor.withValues(alpha: 0.25),
              width: isSelected ? 1.5 : 1.0,
            ),
            boxShadow: isSelected
                ? [BoxShadow(color: textColor.withValues(alpha: 0.2), blurRadius: 4, offset: const Offset(0, 2))]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: textColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  code,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomSummaryBar(AttendanceManagementStats stats) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: Color(0xFFF1F5F9), width: 1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.check_circle_outline,
              iconColor: const Color(0xFF16A34A),
              value: '${stats.presentToday}',
              title: 'Present',
              subtitle: 'Today',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.access_time,
              iconColor: const Color(0xFFEA580C),
              value: '${stats.lateToday}',
              title: 'Late',
              subtitle: 'Today',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.person_outline,
              iconColor: const Color(0xFFDC2626),
              value: '${stats.absentToday}',
              title: 'Absent',
              subtitle: 'Today',
            ),
          ),
          Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _buildSummaryStatItem(
              icon: Icons.work_outline,
              iconColor: const Color(0xFFCA8A04),
              value: '${stats.onLeaveToday}',
              title: 'On Leave',
              subtitle: 'Today',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryStatItem({
    required IconData icon,
    required Color iconColor,
    required String value,
    required String title,
    required String subtitle,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: iconColor, size: 20),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: Color(0xFF1E293B),
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          title,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Color(0xFF475569),
            height: 1.1,
          ),
        ),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 10,
            color: Color(0xFF94A3B8),
            height: 1.1,
          ),
        ),
      ],
    );
  }

  void _openFilterBottomSheet(BuildContext context, AsyncValue<List<Employee>> employeesAsync) {
    final employees = employeesAsync.valueOrNull ?? [];
    final departmentList = ['All Departments', ...Employee.departmentOptions];
    final designationList = ['All Designations', ...Employee.designationOptions];
    final statusList = ['All', 'Present', 'Late', 'Half Day', 'Absent', 'On Duty'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Filter Attendance', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _selectedDepartment = 'All Departments';
                            _selectedDesignation = 'All Designations';
                            _selectedStatus = 'All';
                            _selectedEmployeeId = null;
                          });
                          Navigator.pop(ctx);
                        },
                        child: const Text('Reset', style: TextStyle(color: Color(0xFFEF4444))),
                      ),
                    ],
                  ),
                  const Divider(),
                  const SizedBox(height: 8),
                  SearchableFilterDropdown<String>(
                    width: double.infinity,
                    label: 'Department',
                    value: _selectedDepartment == 'All Departments' ? null : _selectedDepartment,
                    items: departmentList,
                    itemLabel: (item) => item,
                    searchHint: 'Search department...',
                    onChanged: (val) {
                      setState(() {
                        _selectedDepartment = val ?? 'All Departments';
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  SearchableFilterDropdown<String>(
                    width: double.infinity,
                    label: 'Designation',
                    value: _selectedDesignation == 'All Designations' ? null : _selectedDesignation,
                    items: designationList,
                    itemLabel: (item) => item,
                    searchHint: 'Search designation...',
                    onChanged: (val) {
                      setState(() {
                        _selectedDesignation = val ?? 'All Designations';
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  SearchableFilterDropdown<String>(
                    width: double.infinity,
                    label: 'Status',
                    value: _selectedStatus == 'All' ? null : _selectedStatus,
                    items: statusList,
                    itemLabel: (item) => item == 'All' ? 'All Statuses' : item,
                    searchHint: 'Search status...',
                    onChanged: (val) {
                      setState(() {
                        _selectedStatus = val ?? 'All';
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF9CC70A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Apply Filters', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openMonthYearPicker(BuildContext context) {
    int tempYear = _focusedMonth.year;
    int tempMonth = _focusedMonth.month;

    final months = [
      'Jan', 'Feb', 'Mar', 'Apr',
      'May', 'Jun', 'Jul', 'Aug',
      'Sep', 'Oct', 'Nov', 'Dec'
    ];

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 320,
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Title Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Select Month & Year',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const Divider(height: 16),

                    // Year Selector Row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left, color: Color(0xFF475569)),
                          onPressed: () {
                            setDialogState(() {
                              tempYear--;
                            });
                          },
                        ),
                        Text(
                          '$tempYear',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right, color: Color(0xFF475569)),
                          onPressed: () {
                            setDialogState(() {
                              tempYear++;
                            });
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // 12 Months Grid
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        childAspectRatio: 2.2,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                      ),
                      itemCount: 12,
                      itemBuilder: (context, index) {
                        final monthNum = index + 1;
                        final isSelected = monthNum == tempMonth;

                        return InkWell(
                          onTap: () {
                            setState(() {
                              _focusedMonth = DateTime(tempYear, monthNum, 1);
                              _siteMatrixLoadedDays = null;
                            });
                            Navigator.pop(ctx);
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFF9CC70A) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isSelected ? const Color(0xFF9CC70A) : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(
                              months[index],
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                color: isSelected ? Colors.white : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSiteVisitControlToolbar(
    List<SiteVisitRecord> visits,
    List<Employee> employees,
    bool isMobile,
  ) {
    final siteNames = visits.map((v) => v.siteName.trim()).where((s) => s.isNotEmpty).toSet().toList();
    siteNames.sort();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Month Selector & View Mode Switcher Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Month Selector button with Previous / Next Arrows
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.02),
                      blurRadius: 4,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left, size: 18, color: Color(0xFF64748B)),
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(),
                      onPressed: () {
                        setState(() {
                          _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month - 1, 1);
                          _siteMatrixLoadedDays = null;
                        });
                      },
                    ),
                    InkWell(
                      onTap: () => _openMonthYearPicker(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Text(
                          DateFormat('MMMM yyyy').format(_focusedMonth),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right, size: 18, color: Color(0xFF64748B)),
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(),
                      onPressed: () {
                        setState(() {
                          _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 1);
                          _siteMatrixLoadedDays = null;
                        });
                      },
                    ),
                  ],
                ),
              ),

              // Filter Tune Button
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF8FAFC),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                icon: const Icon(Icons.tune_rounded, color: Color(0xFF475569), size: 20),
                onPressed: () => _openSiteVisitFilterBottomSheet(context, visits, employees),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Search Box
          _buildSiteSearchField(),
        ],
      ),
    );
  }

  void _openSiteVisitFilterBottomSheet(
    BuildContext context,
    List<SiteVisitRecord> visits,
    List<Employee> employees,
  ) {
    final departmentList = ['All Departments', ...Employee.departmentOptions];
    final designationList = ['All Designations', ...Employee.designationOptions];
    final siteNames = ['All', ...visits.map((v) => v.siteName.trim()).where((s) => s.isNotEmpty).toSet().toList()..sort()];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Filter Site Visits', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _selectedDepartment = 'All Departments';
                            _selectedDesignation = 'All Designations';
                            _selectedSite = 'All';
                            _selectedEmployeeId = null;
                          });
                          Navigator.pop(ctx);
                        },
                        child: const Text('Reset', style: TextStyle(color: Color(0xFFEF4444))),
                      ),
                    ],
                  ),
                  const Divider(),
                  const SizedBox(height: 8),
                  SearchableFilterDropdown<String>(
                    width: double.infinity,
                    label: 'Department',
                    value: _selectedDepartment == 'All Departments' ? null : _selectedDepartment,
                    items: departmentList,
                    itemLabel: (item) => item,
                    searchHint: 'Search department...',
                    onChanged: (val) {
                      setState(() {
                        _selectedDepartment = val ?? 'All Departments';
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  SearchableFilterDropdown<String>(
                    width: double.infinity,
                    label: 'Designation',
                    value: _selectedDesignation == 'All Designations' ? null : _selectedDesignation,
                    items: designationList,
                    itemLabel: (item) => item,
                    searchHint: 'Search designation...',
                    onChanged: (val) {
                      setState(() {
                        _selectedDesignation = val ?? 'All Designations';
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF9CC70A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Apply Filters', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSiteSearchField() {
    return TextField(
      controller: _searchController,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: 'Search site logs...',
        hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
        prefixIcon: const Icon(Icons.search, size: 20, color: Color(0xFF94A3B8)),
        suffixIcon: _searchController.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18, color: Color(0xFF94A3B8)),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
        filled: true,
        fillColor: const Color(0xFFFAFAFA),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF9CC70A)),
        ),
      ),
      onChanged: (val) => setState(() => _searchQuery = val.trim().toLowerCase()),
    );
  }

  Widget _buildSiteFilterDropdown(List<String> siteNames) {
    return DropdownButtonFormField<String>(
      initialValue: _selectedSite,
      isExpanded: true,
      style: const TextStyle(fontSize: 13, color: Color(0xFF0F172A), fontWeight: FontWeight.w600),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.business_outlined, size: 18, color: Color(0xFF9CC70A)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        filled: true,
        fillColor: const Color(0xFFFAFAFA),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF9CC70A)),
        ),
      ),
      items: [
        const DropdownMenuItem(value: 'All', child: Text('All Sites', overflow: TextOverflow.ellipsis)),
        ...siteNames.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))),
      ],
      onChanged: (val) {
        if (val != null) setState(() => _selectedSite = val);
      },
    );
  }

  Widget _buildSiteVisitSectionHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                _viewMode == AttendanceViewMode.matrix ? Icons.grid_on : Icons.table_rows,
                size: 16,
                color: const Color(0xFF9CC70A),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _viewMode == AttendanceViewMode.matrix ? 'Site Visit Matrix' : 'Site Visit Logs',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1E293B),
              ),
            ),
          ],
        ),
        InkWell(
          onTap: () {
            setState(() {
              _viewMode = _viewMode == AttendanceViewMode.matrix
                  ? AttendanceViewMode.table
                  : AttendanceViewMode.matrix;
            });
          },
          child: Row(
            children: [
              Text(
                _viewMode == AttendanceViewMode.matrix ? 'View Log Table' : 'View Matrix',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_forward, size: 14, color: Color(0xFF475569)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSiteVisitLegend() {
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'Legend:',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFF9CC70A)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.location_on, size: 12, color: Color(0xFF414A51)),
              SizedBox(width: 3),
              Text(
                'Regular Site Visit',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF414A51)),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFFE0F2FE),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Color(0xFF0369A1).withValues(alpha: 0.5)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.location_on, size: 12, color: Color(0xFF0369A1)),
              SizedBox(width: 3),
              Text(
                'On-Duty (OD) Active',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0369A1)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // --- Filtering Helpers ---

  bool _matchesAnyActiveEmployee({
    required int employeeId,
    String employeeCode = '',
    String employeeName = '',
    required Set<int> activeIds,
    required Set<String> activeCodes,
    required Set<String> activeNames,
  }) {
    final normCode = employeeCode.trim().toUpperCase();
    if (normCode.isNotEmpty && activeCodes.contains(normCode)) {
      return true;
    }
    if ((normCode.isEmpty || normCode.startsWith('EMP-')) &&
        employeeId > 0 &&
        activeIds.contains(employeeId)) {
      return true;
    }
    final normName = employeeName.trim().toLowerCase();
    if (normName.isNotEmpty && activeNames.contains(normName)) {
      return true;
    }
    return false;
  }

  ({Set<int> ids, Set<String> codes, Set<String> names}) _buildActiveEmployeeLookup(
    List<Employee> activeEmployees,
  ) {
    final ids = <int>{};
    final codes = <String>{};
    final names = <String>{};
    for (final e in activeEmployees) {
      if (e.id > 0) ids.add(e.id);
      if (e.employeeId.trim().isNotEmpty) {
        codes.add(e.employeeId.trim().toUpperCase());
      }
      if (e.fullName.trim().isNotEmpty) {
        names.add(e.fullName.trim().toLowerCase());
      }
      if (e.name.trim().isNotEmpty) {
        names.add(e.name.trim().toLowerCase());
      }
      final combinedName = '${e.firstName} ${e.lastName}'.trim().toLowerCase();
      if (combinedName.isNotEmpty) {
        names.add(combinedName);
      }
    }
    return (ids: ids, codes: codes, names: names);
  }

  List<AttendanceRecord> _filterRecordsByActiveEmployees(
    List<AttendanceRecord> records,
    List<Employee> activeEmployees,
  ) {
    final lookup = _buildActiveEmployeeLookup(activeEmployees);
    return records.where((r) {
      return _matchesAnyActiveEmployee(
        employeeId: r.employeeId,
        employeeCode: r.employeeCode,
        employeeName: r.employeeName,
        activeIds: lookup.ids,
        activeCodes: lookup.codes,
        activeNames: lookup.names,
      );
    }).toList();
  }

  List<SiteVisitRecord> _filterSiteVisitsByActiveEmployees(
    List<SiteVisitRecord> visits,
    List<Employee> activeEmployees,
  ) {
    final lookup = _buildActiveEmployeeLookup(activeEmployees);
    return visits.where((v) {
      return _matchesAnyActiveEmployee(
        employeeId: v.employeeId,
        employeeName: v.employeeName,
        activeIds: lookup.ids,
        activeCodes: lookup.codes,
        activeNames: lookup.names,
      );
    }).toList();
  }

  List<AttendanceCorrectionRequest> _filterCorrectionRequestsByActiveEmployees(
    List<AttendanceCorrectionRequest> requests,
    List<Employee> activeEmployees,
  ) {
    final lookup = _buildActiveEmployeeLookup(activeEmployees);
    return requests.where((req) {
      return _matchesAnyActiveEmployee(
        employeeId: req.employeeId,
        employeeCode: req.employeeCode,
        employeeName: req.employeeName,
        activeIds: lookup.ids,
        activeCodes: lookup.codes,
        activeNames: lookup.names,
      );
    }).toList();
  }

  List<AttendanceRecord> _filterStaticRecords(List<AttendanceRecord> records, List<Employee> employees) {
    final lookup = _buildActiveEmployeeLookup(employees);
    return records.where((r) {
      if (!_matchesAnyActiveEmployee(
        employeeId: r.employeeId,
        employeeCode: r.employeeCode,
        employeeName: r.employeeName,
        activeIds: lookup.ids,
        activeCodes: lookup.codes,
        activeNames: lookup.names,
      )) {
        return false;
      }
      if (_selectedEmployeeId != null && r.employeeId != _selectedEmployeeId) return false;
      if (_selectedStatus != 'All') {
        final selLower = _selectedStatus.toLowerCase();
        if (selLower == 'on duty' || selLower == 'od') {
          final isOd = r.status.toLowerCase().contains('on duty') ||
              r.status.toLowerCase() == 'od' ||
              (r.notes ?? '').toLowerCase().contains('on duty') ||
              r.verificationStatus.toLowerCase().contains('od') ||
              r.checkInVerificationStatus.toLowerCase().contains('od') ||
              r.sessions.any((s) => s.isOd);
          if (!isOd) return false;
        } else if (r.status.toLowerCase() != selLower) {
          return false;
        }
      }
      if (_searchQuery.isNotEmpty) {
        final empName = r.employeeName.toLowerCase();
        final notes = (r.notes ?? '').toLowerCase();
        if (!empName.contains(_searchQuery) && !notes.contains(_searchQuery)) return false;
      }
      return true;
    }).toList();
  }

  List<Employee> _filterEmployees(List<Employee> employees) {
    return employees.where((e) {
      // Fixed Schedule employees ONLY for Office Attendance
      final isFixed = e.isStaticEmployee || e.workScheduleType.trim().toLowerCase() == 'fixed schedule';
      final isFlexible = e.isDynamicEmployee || e.workScheduleType.trim().toLowerCase() == 'flexible schedule';
      if (!isFixed || (isFlexible && !e.isStaticEmployee)) return false;

      if (_selectedEmployeeId != null && e.id != _selectedEmployeeId) return false;
      if (_selectedDepartment != 'All Departments' && e.department != _selectedDepartment) return false;
      if (_selectedDesignation != 'All Designations' && e.designation != _selectedDesignation) return false;
      if (_searchQuery.isNotEmpty) {
        final name = e.name.toLowerCase();
        if (!name.contains(_searchQuery)) return false;
      }
      return true;
    }).toList();
  }

  DateTime? _parseDateStr(String dateStr) {
    if (dateStr.isEmpty) return null;
    final dt = DateTime.tryParse(dateStr);
    if (dt != null) return dt;
    final parts = dateStr.replaceAll('/', '-').split('-');
    if (parts.length == 3) {
      if (parts[0].length == 4) {
        // yyyy-MM-dd
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) return DateTime(y, m, d);
      } else if (parts[2].length == 4) {
        // dd-MM-yyyy
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final y = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) return DateTime(y, m, d);
      }
    }
    return null;
  }

  String _normalizeDateStr(String dateStr) {
    final dt = _parseDateStr(dateStr);
    if (dt != null) {
      return DateFormat('dd-MM-yyyy').format(dt);
    }
    return dateStr.trim();
  }

  List<SiteVisitRecord> _filterSiteVisits(List<SiteVisitRecord> visits, List<Employee> employees) {
    final empMapById = {for (final e in employees) e.id: e};
    final empMapByName = {
      for (final e in employees) ...{
        if (e.fullName.trim().isNotEmpty) e.fullName.trim().toLowerCase(): e,
        if (e.name.trim().isNotEmpty) e.name.trim().toLowerCase(): e,
        if (e.firstName.trim().isNotEmpty) '${e.firstName} ${e.lastName}'.trim().toLowerCase(): e,
      }
    };

    return visits.where((v) {
      final emp = empMapById[v.employeeId] ?? empMapByName[v.employeeName.trim().toLowerCase()];
      if (emp == null) return false;

      if (_selectedEmployeeId != null && v.employeeId != _selectedEmployeeId && (emp == null || emp.id != _selectedEmployeeId)) {
        return false;
      }
      if (_selectedDepartment != 'All Departments' && emp != null && emp.department != _selectedDepartment) {
        return false;
      }
      if (_selectedDesignation != 'All Designations' && emp != null && emp.designation != _selectedDesignation) {
        return false;
      }
      if (_selectedSite != 'All' && v.siteName.toLowerCase().trim() != _selectedSite.toLowerCase().trim()) {
        return false;
      }

      // Month & Year Filter
      final dt = _parseDateStr(v.visitDate);
      if (dt != null) {
        if (dt.month != _focusedMonth.month || dt.year != _focusedMonth.year) return false;
      }

      if (_searchQuery.isNotEmpty) {
        final name = v.employeeName.toLowerCase();
        final site = v.siteName.toLowerCase();
        final addr = v.address.toLowerCase();
        final notes = v.notes.toLowerCase();
        if (!name.contains(_searchQuery) &&
            !site.contains(_searchQuery) &&
            !addr.contains(_searchQuery) &&
            !notes.contains(_searchQuery)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _handleDeleteStaticRecord(AttendanceRecord record) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Attendance Record'),
        content: Text('Are you sure you want to delete attendance record for ${record.employeeName} on ${record.date}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await ref.read(attendanceManagementRepositoryProvider).deleteAttendanceRecord(record.employeeId, record.date);
      ref.invalidate(attendanceManagementRecordsProvider);
      ref.invalidate(attendanceManagementStatsProvider);
    }
  }

  void _openSiteVisitDetailsDialog(SiteVisitRecord v) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          width: 480,
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.location_on, color: Color(0xFF9CC70A), size: 22),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'Site Visit Details',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(height: 20),
                if (v.photoUrl.isNotEmpty) ...[
                  GestureDetector(
                    onTap: () => _openFullImagePreview(v.photoUrl, v.siteName),
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: _buildSiteVisitImageWidget(v.photoUrl, width: double.infinity, height: 180),
                        ),
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.zoom_in, color: Colors.white, size: 14),
                                SizedBox(width: 4),
                                Text(
                                  'Tap to view full image',
                                  style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                _buildDetailRowItem(Icons.person_outline, 'Employee', v.employeeName),
                _buildDetailRowItem(Icons.business_outlined, 'Site Name', v.siteName),
                _buildDetailRowItem(Icons.calendar_today_outlined, 'Date & Time', '${_normalizeDateStr(v.visitDate)}  ${v.visitTime}'),
                _buildDetailRowItem(Icons.map_outlined, 'Location / Address', v.address.isNotEmpty ? v.address : 'N/A'),
                _buildDetailRowItem(
                  Icons.my_location,
                  'GPS Coordinates',
                  '${v.latitude.toStringAsFixed(6)}, ${v.longitude.toStringAsFixed(6)}',
                  isLink: (v.latitude != 0 || v.longitude != 0),
                  onTap: (v.latitude != 0 || v.longitude != 0)
                      ? () async {
                          final mapsUrl = Uri.parse(
                              'https://www.google.com/maps/search/?api=1&query=${v.latitude},${v.longitude}');
                          if (await canLaunchUrl(mapsUrl)) {
                            await launchUrl(mapsUrl, mode: LaunchMode.externalApplication);
                          }
                        }
                      : null,
                ),
                if (v.notes.isNotEmpty)
                  _buildDetailRowItem(Icons.notes_outlined, 'Purpose / Notes', v.notes),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF9CC70A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetailRowItem(
    IconData icon,
    String label,
    String value, {
    VoidCallback? onTap,
    bool isLink = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: isLink ? const Color(0xFF2563EB) : const Color(0xFF64748B)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 2),
                if (onTap != null)
                  InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              value,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: isLink ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
                                decoration: isLink ? TextDecoration.underline : TextDecoration.none,
                                decorationColor: const Color(0xFF2563EB),
                              ),
                            ),
                          ),
                          if (isLink) ...[
                            const SizedBox(width: 6),
                            const Icon(Icons.open_in_new_rounded, size: 14, color: Color(0xFF2563EB)),
                          ],
                        ],
                      ),
                    ),
                  )
                else
                  Text(
                    value,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- Site Visit Specific Sub-Views ---

  Widget _buildSiteVisitMatrixView(
    List<SiteVisitRecord> visits,
    List<Employee> allEmployees, [
    List<OnDutyAssignment> odAssignments = const [],
    int? daysToShowCount,
  ]) {
    if (visits.isEmpty && odAssignments.isEmpty) {
      return Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        child: const Padding(
          padding: EdgeInsets.all(36),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.location_off_outlined, size: 48, color: Color(0xFF94A3B8)),
                SizedBox(height: 12),
                Text(
                  'No site visit logs found.',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
                ),
                SizedBox(height: 4),
                Text(
                  'Try selecting a different month or clearing search filters.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final empMapById = {for (final e in allEmployees) e.id: e};
    final empMapByName = {
      for (final e in allEmployees) ...{
        if (e.fullName.trim().isNotEmpty) e.fullName.trim().toLowerCase(): e,
        if (e.name.trim().isNotEmpty) e.name.trim().toLowerCase(): e,
        if (e.firstName.trim().isNotEmpty) '${e.firstName} ${e.lastName}'.trim().toLowerCase(): e,
      }
    };

    final daysInMonth = DateUtils.getDaysInMonth(_focusedMonth.year, _focusedMonth.month);
    final daysToShow = (daysToShowCount ?? daysInMonth).clamp(1, daysInMonth);
    final grouped = <String, Map<String, List<SiteVisitRecord>>>{};

    for (final v in visits) {
      final normalizedDate = _normalizeDateStr(v.visitDate);
      final displayName = v.employeeName.trim().isNotEmpty ? v.employeeName.trim() : 'Employee #${v.employeeId}';
      grouped.putIfAbsent(displayName, () => {});
      grouped[displayName]!.putIfAbsent(normalizedDate, () => []);
      grouped[displayName]![normalizedDate]!.add(v);
    }

    // Also include any employee who has OD assignments this month if not already in grouped
    for (final od in odAssignments) {
      final dt = _parseDateStr(od.date);
      if (dt != null && dt.month == _focusedMonth.month && dt.year == _focusedMonth.year) {
        final displayName = od.employeeName.trim().isNotEmpty ? od.employeeName.trim() : 'Employee #${od.employeeId}';
        grouped.putIfAbsent(displayName, () => {});
      }
    }

    final entriesList = grouped.entries.toList();
    const double leftColWidth = 180.0;
    const double dayColWidth = 68.0;
    const double rowHeight = 52.0;
    const double headerHeight = 48.0;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── FROZEN/STICKY FIRST COLUMN (Employee Name) ──
            Container(
              width: leftColWidth,
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(right: BorderSide(color: Color(0xFFE2E8F0), width: 1.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header Cell
                  Container(
                    height: headerHeight,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    color: const Color(0xFFF1F5F9),
                    alignment: Alignment.centerLeft,
                    child: const Text(
                      'Employee Name',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: Color(0xFF1E293B),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Divider(height: 1, thickness: 1, color: Color(0xFFE2E8F0)),
                  // Employee Rows
                  for (final entry in entriesList) ...[
                    (() {
                      final empName = entry.key;
                      final dateMap = entry.value;
                      final allEmpVisits = dateMap.values.expand((list) => list).toList();
                      final firstVisit = allEmpVisits.isNotEmpty ? allEmpVisits.first : null;
                      final odMatch = odAssignments.where((od) => od.employeeName.trim().toLowerCase() == empName.trim().toLowerCase()).firstOrNull;
                      final emp = firstVisit != null
                          ? (empMapById[firstVisit.employeeId] ?? empMapByName[empName.trim().toLowerCase()])
                          : (empMapByName[empName.trim().toLowerCase()] ?? (odMatch != null ? empMapById[odMatch.employeeId] : null));
                      final empPhotoUrl = emp?.profileImageUrl.trim() ?? '';

                      return Container(
                        height: rowHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.centerLeft,
                        child: Row(
                          children: [
                            if (empPhotoUrl.isNotEmpty)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: SmartNetworkImage(
                                    url: empPhotoUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_) => CircleAvatar(
                                      radius: 14,
                                      backgroundColor: const Color(0xFF9CC70A).withValues(alpha: 0.2),
                                      child: Text(
                                        empName.trim().isNotEmpty
                                            ? empName.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join('').toUpperCase()
                                            : 'E',
                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF414A51)),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else
                              CircleAvatar(
                                radius: 14,
                                backgroundColor: const Color(0xFF9CC70A).withValues(alpha: 0.2),
                                child: Text(
                                  empName.trim().isNotEmpty
                                      ? empName.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join('').toUpperCase()
                                      : 'E',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF414A51)),
                                ),
                              ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                empName,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF0F172A)),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      );
                    })(),
                    const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
                  ],
                ],
              ),
            ),

            // ── HORIZONTALLY SCROLLABLE DAYS MATRIX ──
            Expanded(
              child: Scrollbar(
                controller: _siteMatrixScrollController,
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
                    controller: _siteMatrixScrollController,
                    scrollDirection: Axis.horizontal,
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SizedBox(
                  width: daysToShow * dayColWidth + (daysToShow < daysInMonth ? 70.0 : 0.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Days Header Row
                      Container(
                        height: headerHeight,
                        color: const Color(0xFFF1F5F9),
                        child: Row(
                          children: [
                            for (int day = 1; day <= daysToShow; day++)
                              SizedBox(
                                width: dayColWidth,
                                child: Center(
                                  child: Text(
                                    '$day',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ),
                            if (daysToShow < daysInMonth)
                              SizedBox(
                                width: 70,
                                child: Center(
                                  child: InkWell(
                                    onTap: () {
                                      final next = (daysToShow + 7).clamp(daysToShow + 1, daysInMonth);
                                      setState(() {
                                        _siteMatrixLoadedDays = next;
                                      });
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE2E8F0),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '+${daysInMonth - daysToShow}',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF475569),
                                            ),
                                          ),
                                          const SizedBox(width: 2),
                                          const Icon(Icons.arrow_forward_ios, size: 8, color: Color(0xFF475569)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, thickness: 1, color: Color(0xFFE2E8F0)),

                      // Days Data Rows
                      for (final entry in entriesList) ...[
                        (() {
                          final empName = entry.key;
                          final dateMap = entry.value;
                          final allEmpVisits = dateMap.values.expand((list) => list).toList();
                          final firstVisit = allEmpVisits.isNotEmpty ? allEmpVisits.first : null;
                          final odMatch = odAssignments.where((od) => od.employeeName.trim().toLowerCase() == empName.trim().toLowerCase()).firstOrNull;
                          final emp = firstVisit != null
                              ? (empMapById[firstVisit.employeeId] ?? empMapByName[empName.trim().toLowerCase()])
                              : (empMapByName[empName.trim().toLowerCase()] ?? (odMatch != null ? empMapById[odMatch.employeeId] : null));

                          return Container(
                            height: rowHeight,
                            color: Colors.white,
                            child: Row(
                              children: [
                                for (int day = 1; day <= daysToShow; day++) ...[
                                  (() {
                                    final dayDate = DateTime(_focusedMonth.year, _focusedMonth.month, day);
                                    final dateStr = DateFormat('dd-MM-yyyy').format(dayDate);
                                    final dayVisits = dateMap[dateStr] ?? [];

                                    final dayOD = odAssignments.where((od) {
                                      final empMatch = (emp != null && od.employeeId == emp.id) ||
                                          od.employeeName.trim().toLowerCase() == empName.trim().toLowerCase();
                                      final dateMatch = _normalizeDateStr(od.date) == dateStr;
                                      return empMatch && dateMatch;
                                    }).toList();

                                    if (dayVisits.isEmpty && dayOD.isEmpty) {
                                      return const SizedBox(
                                        width: dayColWidth,
                                        child: Center(child: Text('-', style: TextStyle(color: Colors.grey))),
                                      );
                                    }

                                    if (dayVisits.isEmpty && dayOD.isNotEmpty) {
                                      return SizedBox(
                                        width: dayColWidth,
                                        child: Center(
                                          child: InkWell(
                                            onTap: () => _openDaySiteTimelineDialog(empName, dateStr, dayVisits, dayOD),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFE0F2FE),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: const Color(0xFF0369A1).withValues(alpha: 0.5)),
                                              ),
                                              child: const Text(
                                                'OD',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF0369A1),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }

                                    final isOnOD = dayOD.isNotEmpty;
                                    final badgeBgColor = isOnOD
                                        ? const Color(0xFFE0F2FE)
                                        : const Color(0xFF9CC70A).withValues(alpha: 0.15);
                                    final badgeBorderColor = isOnOD
                                        ? const Color(0xFF0369A1).withValues(alpha: 0.5)
                                        : const Color(0xFF9CC70A);
                                    final badgeContentColor = isOnOD
                                        ? const Color(0xFF0369A1)
                                        : const Color(0xFF414A51);

                                    return SizedBox(
                                      width: dayColWidth,
                                      child: Center(
                                        child: InkWell(
                                          onTap: () => _openDaySiteTimelineDialog(empName, dateStr, dayVisits, dayOD),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: badgeBgColor,
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(color: badgeBorderColor),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.location_on,
                                                  size: 13,
                                                  color: badgeContentColor,
                                                ),
                                                const SizedBox(width: 2),
                                                Text(
                                                  '${dayVisits.length} ${dayVisits.length == 1 ? 'site' : 'sites'}',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold,
                                                    color: badgeContentColor,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  })(),
                                ],
                                if (daysToShow < daysInMonth)
                                  const SizedBox(
                                    width: 70,
                                    child: Center(
                                      child: Text('...', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        })(),
                        const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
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
      ),
    );
  }

  Widget _buildSiteVisitTable(List<SiteVisitRecord> visits) {
    if (visits.isEmpty) {
      return Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        child: const Padding(
          padding: EdgeInsets.all(36),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.location_off_outlined, size: 48, color: Color(0xFF94A3B8)),
                SizedBox(height: 12),
                Text(
                  'No site visit logs found.',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
                ),
                SizedBox(height: 4),
                Text(
                  'Try selecting a different month or clearing search filters.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
            dataRowMinHeight: 56,
            dataRowMaxHeight: 64,
            columns: const [
              DataColumn(label: Text('Employee', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
              DataColumn(label: Text('Site Name', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
              DataColumn(label: Text('Date & Time', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
              DataColumn(label: Text('Address / GPS', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
              DataColumn(label: Text('Photo', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
              DataColumn(label: Text('Notes', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
              DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E293B)))),
            ],
            rows: visits.map((v) {
              return DataRow(
                cells: [
                  DataCell(
                    InkWell(
                      onTap: () => _openSiteVisitDetailsDialog(v),
                      child: Row(
                        children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: const Color(0xFF9CC70A).withValues(alpha: 0.2),
                              child: Text(
                                v.employeeName.trim().isNotEmpty
                                    ? v.employeeName.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join('').toUpperCase()
                                    : 'E',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF414A51)),
                              ),
                            ),
                          const SizedBox(width: 8),
                          Text(v.employeeName, style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
                        ],
                      ),
                    ),
                  ),
                  DataCell(
                    InkWell(
                      onTap: () => _openSiteVisitDetailsDialog(v),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF7FEE7),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF9CC70A).withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on, size: 14, color: Color(0xFF414A51)),
                            const SizedBox(width: 4),
                            Text(v.siteName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF414A51))),
                          ],
                        ),
                      ),
                    ),
                  ),
                  DataCell(
                    InkWell(
                      onTap: () => _openSiteVisitDetailsDialog(v),
                      child: Text('${v.visitDate}\n${v.visitTime}', style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                    ),
                  ),
                  DataCell(
                    InkWell(
                      onTap: () => _openSiteVisitDetailsDialog(v),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            v.address.isNotEmpty ? v.address : 'GPS Recorded',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFF0F172A)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${v.latitude.toStringAsFixed(4)}, ${v.longitude.toStringAsFixed(4)}',
                            style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  DataCell(
                    v.photoUrl.isNotEmpty
                        ? GestureDetector(
                            onTap: () => _openFullImagePreview(v.photoUrl, v.siteName),
                            child: _buildSiteVisitImageWidget(v.photoUrl, width: 40, height: 40),
                          )
                        : const Text('-', style: TextStyle(color: Colors.grey)),
                  ),
                  DataCell(
                    InkWell(
                      onTap: () => _openSiteVisitDetailsDialog(v),
                      child: Text(
                        v.notes.isEmpty ? '-' : v.notes,
                        style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Color(0xFF475569)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF475569)),
                          tooltip: 'Edit Site Visit',
                          onPressed: () => _openAdminSiteEntryDialog(v),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                          tooltip: 'Delete Site Visit',
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Delete Site Visit'),
                                content: Text('Delete site visit record for ${v.employeeName} at ${v.siteName}?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444), foregroundColor: Colors.white),
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Delete'),
                                  ),
                                ],
                              ),
                            );

                            if (confirm == true) {
                              await ref.read(siteVisitAttendanceManagementRepositoryProvider).deleteSiteVisit(v.id);
                              ref.invalidate(allSiteVisitsProvider);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  Widget _buildSiteVisitImageWidget(String photoUrl, {double width = 52, double height = 52}) {
    if (photoUrl.isEmpty) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: const Icon(Icons.location_on, color: Color(0xFF9CC70A), size: 22),
      );
    }

    Widget imageChild = SizedBox(
      width: width,
      height: height,
      child: SmartNetworkImage(
        url: photoUrl,
        fit: BoxFit.cover,
        errorBuilder: (_) => Container(
          width: width,
          height: height,
          color: const Color(0xFFF1F5F9),
          child: const Icon(Icons.broken_image_outlined, size: 20, color: Colors.grey),
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: imageChild,
    );
  }

  void _openFullImagePreview(String photoUrl, String siteName) {
    final size = MediaQuery.of(context).size;
    final isMobile = size.width < 600;
    final dialogWidth = isMobile ? (size.width * 0.92).clamp(280.0, 500.0) : 500.0;
    final imgWidth = dialogWidth - 32;
    final imgHeight = (imgWidth * 0.75).clamp(200.0, 360.0);

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 24, vertical: 24),
        child: Container(
          width: dialogWidth,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Captured Site Photo ($siteName)',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _buildSiteVisitImageWidget(photoUrl, width: imgWidth, height: imgHeight),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openDaySiteTimelineDialog(
    String employeeName,
    String dateStr,
    List<SiteVisitRecord> dayVisits, [
    List<OnDutyAssignment> dayOD = const [],
  ]) {
    final size = MediaQuery.of(context).size;
    final isMobile = size.width < 768;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16, vertical: 24),
        titlePadding: EdgeInsets.fromLTRB(isMobile ? 16 : 20, 18, isMobile ? 16 : 20, 12),
        contentPadding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 20, vertical: 8),
        actionsPadding: EdgeInsets.fromLTRB(isMobile ? 16 : 20, 8, isMobile ? 16 : 20, 16),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF9CC70A).withValues(alpha: 0.18),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.location_on_outlined, color: Color(0xFF414A51), size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Site Visits: $employeeName ($dateStr)',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isMobile ? size.width * 0.95 : 520,
            maxHeight: size.height * 0.75,
          ),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (dayOD.isNotEmpty) ...[
                  ...dayOD.map((od) => Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0F2FE).withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF0369A1).withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0369A1).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.badge_outlined, color: Color(0xFF0369A1), size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      'On-Duty: ${od.destination.isNotEmpty ? od.destination : od.destinationName}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0369A1)),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0369A1),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      od.status.replaceAll('_', ' ').toUpperCase(),
                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                                    ),
                                  ),
                                ],
                              ),
                              if (od.purpose.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Purpose: ${od.purpose}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF334155)),
                                ),
                              ],
                              if (od.destinationLatitude != null && od.destinationLongitude != null) ...[
                                const SizedBox(height: 6),
                                InkWell(
                                  onTap: () async {
                                    final mapsUrl = Uri.parse(
                                        'https://www.google.com/maps/search/?api=1&query=${od.destinationLatitude},${od.destinationLongitude}');
                                    if (await canLaunchUrl(mapsUrl)) {
                                      await launchUrl(mapsUrl, mode: LaunchMode.externalApplication);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(4),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Padding(
                                          padding: EdgeInsets.only(top: 2),
                                          child: Icon(Icons.pin_drop_rounded, size: 14, color: Color(0xFF2563EB)),
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            od.destinationAddress.isNotEmpty ? od.destinationAddress : 'View Destination on Google Maps',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0xFF2563EB),
                                              fontWeight: FontWeight.w600,
                                              decoration: TextDecoration.underline,
                                            ),
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Padding(
                                          padding: EdgeInsets.only(top: 2),
                                          child: Icon(Icons.open_in_new, size: 11, color: Color(0xFF2563EB)),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ] else if (od.destinationAddress.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(top: 2),
                                      child: Icon(Icons.location_on_outlined, size: 14, color: Color(0xFF64748B)),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        od.destinationAddress,
                                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  )),
                ],
                ...dayVisits.whereType<SiteVisitRecord>().map((v) {
                  final isOdVisit = dayOD.isNotEmpty ||
                      v.notes.toLowerCase().contains('od') ||
                      v.notes.toLowerCase().contains('on duty') ||
                      v.siteName.toLowerCase().contains('on duty');

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Photo Image Thumbnail with Tap to View Full Screen
                        GestureDetector(
                          onTap: () {
                            if (v.photoUrl.isNotEmpty) {
                              _openFullImagePreview(v.photoUrl, v.siteName);
                            }
                          },
                          child: Stack(
                            children: [
                              _buildSiteVisitImageWidget(v.photoUrl, width: 56, height: 56),
                              if (v.photoUrl.isNotEmpty)
                                Positioned(
                                  right: 2,
                                  bottom: 2,
                                  child: Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.zoom_in, color: Colors.white, size: 12),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            v.siteName,
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (isOdVisit) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFE0F2FE),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: const Color(0xFF0369A1).withValues(alpha: 0.4)),
                                            ),
                                            child: const Text(
                                              'On-Duty',
                                              style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Color(0xFF0369A1)),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF7FEE7),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFF9CC70A).withValues(alpha: 0.3)),
                                    ),
                                    child: Text(
                                      v.visitTime,
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF9CC70A)),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              // Location with Google Maps link
                              if (v.latitude != 0 || v.longitude != 0)
                                InkWell(
                                  onTap: () async {
                                    final mapsUrl = Uri.parse(
                                        'https://www.google.com/maps/search/?api=1&query=${v.latitude},${v.longitude}');
                                    if (await canLaunchUrl(mapsUrl)) {
                                      await launchUrl(mapsUrl, mode: LaunchMode.externalApplication);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(4),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Padding(
                                          padding: EdgeInsets.only(top: 2),
                                          child: Icon(Icons.pin_drop_rounded, size: 14, color: Color(0xFF2563EB)),
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            v.address.isNotEmpty ? v.address : 'View location on Google Maps',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0xFF2563EB),
                                              fontWeight: FontWeight.w600,
                                              decoration: TextDecoration.underline,
                                            ),
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Padding(
                                          padding: EdgeInsets.only(top: 2),
                                          child: Icon(Icons.open_in_new, size: 11, color: Color(0xFF2563EB)),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else if (v.address.isNotEmpty)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(top: 2),
                                      child: Icon(Icons.location_on_outlined, size: 14, color: Color(0xFF64748B)),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        v.address,
                                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              if (v.notes.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text('Notes: ${v.notes}', style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Color(0xFF475569))),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF414A51),
              textStyle: const TextStyle(fontWeight: FontWeight.bold),
            ),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _KpiData {
  _KpiData({
    required this.label,
    required this.value,
    required this.subtext,
    required this.iconColor,
    required this.bgColor,
    required this.icon,
    this.isGrowth = false,
  });

  final String label;
  final String value;
  final String subtext;
  final Color iconColor;
  final Color bgColor;
  final IconData icon;
  final bool isGrowth;
}

class SearchableFilterDropdown<T> extends StatelessWidget {
  const SearchableFilterDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
    this.searchHint = 'Search...',
    this.width,
  });

  final String label;
  final T? value;
  final List<T> items;
  final String Function(T item) itemLabel;
  final ValueChanged<T?> onChanged;
  final String searchHint;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final selectedText = value != null ? itemLabel(value as T) : label;

    return SizedBox(
      width: width,
      child: InkWell(
        onTap: () => _openSearchDialog(context),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  selectedText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: value != null ? FontWeight.w600 : FontWeight.normal,
                    color: const Color(0xFF0F172A),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 18, color: Color(0xFF64748B)),
            ],
          ),
        ),
      ),
    );
  }

  void _openSearchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => _SearchFilterDialog<T>(
        title: label,
        searchHint: searchHint,
        items: items,
        selectedValue: value,
        itemLabel: itemLabel,
        onSelected: (val) {
          onChanged(val);
          Navigator.pop(ctx);
        },
      ),
    );
  }
}

class _SearchFilterDialog<T> extends StatefulWidget {
  const _SearchFilterDialog({
    required this.title,
    required this.searchHint,
    required this.items,
    required this.selectedValue,
    required this.itemLabel,
    required this.onSelected,
  });

  final String title;
  final String searchHint;
  final List<T> items;
  final T? selectedValue;
  final String Function(T item) itemLabel;
  final ValueChanged<T?> onSelected;

  @override
  State<_SearchFilterDialog<T>> createState() => _SearchFilterDialogState<T>();
}

class _SearchFilterDialogState<T> extends State<_SearchFilterDialog<T>> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.items.where((item) {
      final label = widget.itemLabel(item).toLowerCase();
      return label.contains(_query.toLowerCase());
    }).toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Container(
        width: 360,
        height: 420,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: widget.searchHint,
                hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFF94A3B8)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
              ),
              onChanged: (val) => setState(() => _query = val.trim()),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('No matching items', style: TextStyle(fontSize: 12, color: Colors.grey)))
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        final isSelected = item == widget.selectedValue;
                        final label = widget.itemLabel(item);

                        return ListTile(
                          dense: true,
                          title: Text(
                            label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                              color: isSelected ? const Color(0xFF9CC70A) : const Color(0xFF0F172A),
                            ),
                          ),
                          trailing: isSelected ? const Icon(Icons.check, size: 16, color: Color(0xFF9CC70A)) : null,
                          onTap: () => widget.onSelected(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}


