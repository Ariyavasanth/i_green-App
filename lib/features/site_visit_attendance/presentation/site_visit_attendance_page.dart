import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/smart_network_image.dart';
import '../../employee/domain/employee.dart';
import '../../leave/domain/leave_request.dart';
import '../../leave/domain/leave_type.dart';
import '../../leave/providers/leave_providers.dart';
import '../../leave/presentation/my_leave_requests_page.dart';
import '../../projects/presentation/dialogs/project_picker_dialog.dart';
import '../../projects/providers/project_providers.dart';
import '../domain/site_visit_record.dart';
import '../providers/site_visit_attendance_providers.dart';
import 'site_visit_camera_page.dart';

class SiteVisitAttendancePage extends ConsumerStatefulWidget {
  const SiteVisitAttendancePage({super.key});

  @override
  ConsumerState<SiteVisitAttendancePage> createState() => _SiteVisitAttendancePageState();
}

class _SiteVisitAttendancePageState extends ConsumerState<SiteVisitAttendancePage> {
  int _activeTab = 0; // 0: Home, 1: Calendar, 2: Leave
  DateTime _focusedMonth = DateTime.now();
  DateTime _selectedDate = DateTime.now();
  bool _showVisitForm = false;
  bool _saving = false;
  final _scrollController = ScrollController();
  final _captureCardKey = GlobalKey();

  String? _selectedProjectId;
  String? _selectedProjectCode;
  final _siteController = TextEditingController();
  final _notesController = TextEditingController();

  String _statusFilter = 'All';
  String _requestTypeFilter = 'All';
  String _leaveTypeFilter = 'All';
  DateTime? _filterFromDate;
  DateTime? _filterToDate;

  String _formatKey(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';

  Future<void> _openMap(double latitude, double longitude, {String address = ''}) async {
    final query = (latitude != 0.0 || longitude != 0.0)
        ? '$latitude,$longitude'
        : (address.isNotEmpty ? Uri.encodeComponent(address) : '');

    if (query.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No location coordinates or address available for this record.')),
        );
      }
      return;
    }

    final Uri googleMapsUrl = Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    final Uri geoUrl = Uri.parse('geo:$latitude,$longitude?q=$query');

    try {
      if (await canLaunchUrl(googleMapsUrl)) {
        await launchUrl(googleMapsUrl, mode: LaunchMode.externalApplication);
        return;
      }
      if (await canLaunchUrl(geoUrl)) {
        await launchUrl(geoUrl, mode: LaunchMode.externalApplication);
        return;
      }
      // Direct launch fallback without canLaunchUrl check (fixes Android 11+ package visibility restriction)
      await launchUrl(googleMapsUrl, mode: LaunchMode.externalApplication);
    } catch (_) {
      try {
        await launchUrl(googleMapsUrl, mode: LaunchMode.platformDefault);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not open map: $e')),
          );
        }
      }
    }
  }

  void _openPhotoViewer(BuildContext context, String photoUrl) {
    if (photoUrl.isEmpty) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
            Flexible(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: InteractiveViewer(
                  child: SmartNetworkImage(
                    url: photoUrl,
                    fit: BoxFit.contain,
                    errorBuilder: (_) => const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('Failed to load photo', style: TextStyle(color: Colors.white)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _openCaptureForm() {
    setState(() => _showVisitForm = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _captureCardKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          alignment: 0.1,
        );
      } else {
        _scrollToBottom();
      }
    });
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Widget _cardShell(Widget child) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _buildCountChip(String label) {
    final color = AppColors.active;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
    );
  }

  Widget _legend(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
        ],
      );

  Future<void> _confirmRemoveAttendance(List<SiteVisitRecord> visits) async {
    if (visits.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No attendance record to remove.')),
      );
      return;
    }

    final record = visits.last;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove attendance?'),
        content: Text('Delete the latest entry for ${record.siteName} at ${record.visitTime}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await ref.read(siteVisitAttendanceRepositoryProvider).deleteVisit(record.id);
    final currentEmp = ref.read(currentEmployeeProvider);
    ref.invalidate(allSiteVisitRecordsProvider(null));
    ref.invalidate(siteVisitRecordsProvider);
    if (currentEmp != null) {
      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: currentEmp.id,
        employeeUuid: currentEmp.employeeUuid,
        employeeCode: currentEmp.employeeId,
        visitDate: _formatKey(DateTime.now()),
      )));
      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: currentEmp.id,
        employeeUuid: currentEmp.employeeUuid,
        employeeCode: currentEmp.employeeId,
        visitDate: _formatKey(_selectedDate),
      )));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Attendance removed.')),
    );
  }

  int _roughHoursBetween(String start, String end) {
    int minutes(String value) {
      final parsed = DateFormat('hh:mm a').parse(value);
      return parsed.hour * 60 + parsed.minute;
    }

    final diff = minutes(end) - minutes(start);
    return diff < 0 ? 0 : diff ~/ 60;
  }

  DateTime? _parseDateKey(String value) {
    if (value.isEmpty) return null;
    try {
      final isoDate = DateTime.tryParse(value);
      if (isoDate != null) return isoDate;
      final parts = value.split('-');
      if (parts.length == 3) {
        if (parts[0].length == 4) {
          return DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
        } else {
          return DateTime(int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0]));
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _openCameraAndSave(Employee employee) async {
    final siteName = _siteController.text.trim();
    if (_selectedProjectCode == null || _selectedProjectCode!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a Project Code before taking attendance.')),
      );
      return;
    }
    if (siteName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a site name before opening the camera.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final pickedPath = await Navigator.of(context, rootNavigator: true).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => SiteVisitCameraPage(
            title: 'Site Visit Photo',
            subtitle: siteName.isNotEmpty ? siteName : 'Live site attendance photo',
          ),
        ),
      );
      if (pickedPath == null || pickedPath.isEmpty) {
        return;
      }

      final position = await _getCurrentLocationWithPermissionPrompt();
      final now = DateTime.now();
      final visitDate = DateFormat('dd-MM-yyyy').format(now);
      final visitTime = DateFormat('hh:mm a').format(now);
      final repo = ref.read(siteVisitAttendanceRepositoryProvider);
      final stampedAsset = await repo.createVisitPhotoUrl(
        localImagePath: pickedPath,
        employeeName: employee.fullName,
        siteName: siteName,
        visitDate: visitDate,
        visitTime: visitTime,
        latitude: position.latitude,
        longitude: position.longitude,
      );

      await repo.saveVisit(
        SiteVisitRecord(
          id: 0,
          employeeId: employee.id,
          employeeUuid: employee.employeeUuid,
          employeeCode: employee.employeeId,
          employeeName: employee.fullName,
          siteName: siteName,
          projectCode: _selectedProjectCode,
          projectId: _selectedProjectId,
          visitDate: visitDate,
          visitTime: visitTime,
          photoUrl: stampedAsset.url,
          photoPublicId: stampedAsset.publicId,
          latitude: position.latitude,
          longitude: position.longitude,
          address: '',
          notes: _notesController.text.trim(),
          createdAt: DateTime.now().toIso8601String(),
        ),
      );

      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: employee.id,
        employeeUuid: employee.employeeUuid,
        employeeCode: employee.employeeId,
        visitDate: _formatKey(DateTime.now()),
      )));
      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: employee.id,
        employeeUuid: employee.employeeUuid,
        employeeCode: employee.employeeId,
        visitDate: _formatKey(_selectedDate),
      )));
      ref.invalidate(allSiteVisitRecordsProvider(null));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Site visit saved successfully.')),
        );
        setState(() {
          _saving = false;
          _showVisitForm = false;
          _siteController.clear();
          _notesController.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openCheckoutAndSave(Employee employee) async {
    if (_saving) return;

    final todayKey = _formatKey(DateTime.now());
    final currentVisits = ref
            .read(siteVisitRecordsForEmployeeProvider((
              employeeId: employee.id,
              employeeUuid: employee.employeeUuid,
              employeeCode: employee.employeeId,
              visitDate: todayKey,
            )))
            .value ??
        [];
    if (currentVisits.any((v) => v.siteName == 'Day Checkout')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You have already checked out for today.')),
        );
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Check Out for the Day?'),
        content: const Text('Are you sure you want to record your checkout for today?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF9CC70A),
              foregroundColor: const Color(0xFF414A51),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Check Out'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    if (_saving) return;

    setState(() => _saving = true);
    try {
      final position = await _getCurrentLocationWithPermissionPrompt();
      final now = DateTime.now();
      final visitDate = DateFormat('dd-MM-yyyy').format(now);
      final visitTime = DateFormat('hh:mm a').format(now);
      final repo = ref.read(siteVisitAttendanceRepositoryProvider);

      await repo.saveDayCheckout(
        employeeId: employee.id,
        employeeUuid: employee.employeeUuid,
        employeeCode: employee.employeeId,
        employeeName: employee.fullName,
        visitDate: visitDate,
        visitTime: visitTime,
        latitude: position.latitude,
        longitude: position.longitude,
      );

      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: employee.id,
        employeeUuid: employee.employeeUuid,
        employeeCode: employee.employeeId,
        visitDate: _formatKey(DateTime.now()),
      )));
      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: employee.id,
        employeeUuid: employee.employeeUuid,
        employeeCode: employee.employeeId,
        visitDate: _formatKey(_selectedDate),
      )));
      ref.invalidate(allSiteVisitRecordsProvider(null));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Day checkout saved successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<Position> _getCurrentLocationWithPermissionPrompt() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception(
        'Location services are turned off. Please enable location from your phone settings and try again.',
      );
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      throw Exception(
        'Location permission is denied. Please allow location access when the phone prompt appears.',
      );
    }

    if (permission == LocationPermission.deniedForever) {
      throw Exception(
        'Location permission is permanently denied. Open system settings and allow location access for this app.',
      );
    }

    return Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _siteController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentEmp = ref.watch(currentEmployeeProvider);
    if (currentEmp == null) {
      return const Scaffold(
        backgroundColor: Color(0xFFF8FAFC),
        body: Center(child: Text('No employee profile found.')),
      );
    }

    final todayKey = _formatKey(DateTime.now());
    final selectedKey = _formatKey(_selectedDate);
    final todayVisitsAsync = ref.watch(
      siteVisitRecordsForEmployeeProvider((
        employeeId: currentEmp.id,
        employeeUuid: currentEmp.employeeUuid,
        employeeCode: currentEmp.employeeId,
        visitDate: todayKey,
      )),
    );
    final selectedVisitsAsync = ref.watch(
      siteVisitRecordsForEmployeeProvider((
        employeeId: currentEmp.id,
        employeeUuid: currentEmp.employeeUuid,
        employeeCode: currentEmp.employeeId,
        visitDate: selectedKey,
      )),
    );
    final allVisitsAsync = ref.watch(allSiteVisitRecordsProvider(null));
    final leaveAsync = ref.watch(leaveRequestsProvider(currentEmp.id));

    Widget bodyContent;
    if (_activeTab == 0) {
      bodyContent = _buildSiteVisitHomeTab(currentEmp, todayVisitsAsync, selectedVisitsAsync);
    } else if (_activeTab == 1) {
      bodyContent = leaveAsync.when(
        loading: () => const Center(child: CircularProgressIndicator(color: Color(0xFF9CC70A))),
        error: (e, _) => Text('Error loading leaves: $e'),
        data: (leaveRequests) => allVisitsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator(color: Color(0xFF9CC70A))),
          error: (e, _) => Text('Error loading site visits: $e'),
          data: (allVisits) {
            final currentUuid = currentEmp.employeeUuid.trim();
            final currentCode = currentEmp.employeeId.trim().toUpperCase();
            final empVisits = allVisits.where((v) {
              if (currentUuid.isNotEmpty && v.employeeUuid.isNotEmpty) {
                return v.employeeUuid == currentUuid;
              }
              if (currentCode.isNotEmpty && v.employeeCode.isNotEmpty) {
                return v.employeeCode.trim().toUpperCase() == currentCode;
              }
              return v.employeeId == currentEmp.id;
            }).toList();
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildCalendar(leaveRequests.cast<LeaveRequest>(), empVisits),
                  const SizedBox(height: 20),
                  _buildSelectedDaySection(selectedVisitsAsync),
                ],
              ),
            );
          },
        ),
      );
    } else {
      bodyContent = _buildLeaveTab(currentEmp, leaveAsync);
    }

    Future<void> refreshSiteVisitData() async {
      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: currentEmp.id,
        employeeUuid: currentEmp.employeeUuid,
        employeeCode: currentEmp.employeeId,
        visitDate: todayKey,
      )));
      ref.invalidate(siteVisitRecordsForEmployeeProvider((
        employeeId: currentEmp.id,
        employeeUuid: currentEmp.employeeUuid,
        employeeCode: currentEmp.employeeId,
        visitDate: selectedKey,
      )));
      ref.invalidate(allSiteVisitRecordsProvider(null));
      ref.invalidate(leaveRequestsProvider(currentEmp.id));
      ref.invalidate(allLeaveRequestsProvider);
      await Future.delayed(const Duration(milliseconds: 300));
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        top: false,
        bottom: true,
        child: RefreshIndicator(
          color: const Color(0xFF9CC70A),
          onRefresh: refreshSiteVisitData,
          child: bodyContent,
        ),
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: BottomNavigationBar(
          currentIndex: _activeTab,
          onTap: (index) => setState(() => _activeTab = index),
          backgroundColor: Colors.white,
          selectedItemColor: const Color(0xFF9CC70A),
          unselectedItemColor: const Color(0xFF94A3B8),
          selectedLabelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 12),
          elevation: 8,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.home_outlined),
              activeIcon: Icon(Icons.home),
              label: 'Home',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.calendar_month_outlined),
              activeIcon: Icon(Icons.calendar_month),
              label: 'Calendar',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.event_note_outlined),
              activeIcon: Icon(Icons.event_note),
              label: 'Leave',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSiteVisitHomeTab(
    Employee currentEmp,
    AsyncValue<List<SiteVisitRecord>> todayVisitsAsync,
    AsyncValue<List<SiteVisitRecord>> selectedVisitsAsync,
  ) {
    return SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTodayOverviewCard(currentEmp, todayVisitsAsync),
          const SizedBox(height: 20),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: _showVisitForm ? _buildCaptureCard(currentEmp) : const SizedBox.shrink(),
          ),
          if (_showVisitForm) const SizedBox(height: 20),
          _buildSelectedDaySection(selectedVisitsAsync),
        ],
      ),
    );
  }

  Widget _buildTodayOverviewCard(Employee employee, AsyncValue<List<SiteVisitRecord>> todayVisitsAsync) {
    final today = DateTime.now();
    final dateStr = DateFormat('EEEE, dd MMMM yyyy').format(today);

    return todayVisitsAsync.when(
      loading: () => _cardShell(const Center(child: CircularProgressIndicator())),
      error: (e, _) => _cardShell(Text('Error loading today\'s site visits: $e')),
      data: (visits) {
        final hasCheckedOut = visits.any((v) => v.siteName == 'Day Checkout');
        final checkoutRecord = visits.where((v) => v.siteName == 'Day Checkout').firstOrNull;
        final actualVisits = visits.where((v) => v.siteName != 'Day Checkout').toList();

        final statusText = visits.isEmpty
            ? 'No site visit logged yet'
            : (hasCheckedOut
                ? 'Checked out for the day at ${checkoutRecord?.visitTime ?? ''}'
                : 'At ${visits.last.siteName} since ${visits.last.visitTime}');
        final visitCountLabel = actualVisits.isEmpty ? '0 sites today' : '${actualVisits.length} sites today';

        final firstVisit = actualVisits.isNotEmpty ? actualVisits.first : (visits.isNotEmpty ? visits.first : null);
        final locationName = firstVisit != null
            ? (firstVisit.siteName.isNotEmpty ? firstVisit.siteName : (firstVisit.address.isNotEmpty ? firstVisit.address : 'Tambaram'))
            : 'Tambaram';
        final lat = firstVisit?.latitude ?? 12.9249;
        final lng = firstVisit?.longitude ?? 80.1000;
        final startTime = firstVisit?.visitTime ?? '10:00 PM';

        String workTimeStr = '00h 00m / 09h';
        if (firstVisit != null) {
          try {
            final now = DateTime.now();
            final parts = startTime.split(' ');
            final tParts = parts[0].split(':');
            var h = int.parse(tParts[0]);
            final m = int.parse(tParts[1]);
            if (parts.length > 1 && parts[1].toUpperCase() == 'PM' && h < 12) h += 12;
            if (parts.length > 1 && parts[1].toUpperCase() == 'AM' && h == 12) h = 0;
            final startDt = DateTime(now.year, now.month, now.day, h, m);
            DateTime endDt = now;
            if (hasCheckedOut && checkoutRecord != null) {
              final cParts = checkoutRecord.visitTime.split(' ');
              final ctParts = cParts[0].split(':');
              var ch = int.parse(ctParts[0]);
              final cm = int.parse(ctParts[1]);
              if (cParts.length > 1 && cParts[1].toUpperCase() == 'PM' && ch < 12) ch += 12;
              if (cParts.length > 1 && cParts[1].toUpperCase() == 'AM' && ch == 12) ch = 0;
              endDt = DateTime(now.year, now.month, now.day, ch, cm);
            }
            final diff = endDt.difference(startDt);
            if (!diff.isNegative) {
              final hours = diff.inHours.toString().padLeft(2, '0');
              final mins = (diff.inMinutes % 60).toString().padLeft(2, '0');
              workTimeStr = '${hours}h ${mins}m / 09h';
            }
          } catch (_) {}
        }

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.location_on_outlined, color: AppColors.active, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Today\'s Site Visit Attendance',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          dateStr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildCountChip(visitCountLabel),
                ],
              ),
              const SizedBox(height: 16),

              if (visits.isNotEmpty) ...[
                if (firstVisit != null && firstVisit.photoUrl.isNotEmpty) ...[
                  GestureDetector(
                    onTap: () => _openPhotoViewer(context, firstVisit.photoUrl),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        height: 140,
                        width: double.infinity,
                        color: Colors.black12,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: SmartNetworkImage(
                                url: firstVisit.photoUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_) => const Center(
                                  child: Icon(Icons.broken_image_outlined, color: Colors.white),
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.zoom_in, color: Colors.white, size: 14),
                                    SizedBox(width: 4),
                                    Text(
                                      'Tap to enlarge photo',
                                      style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.check_circle, color: hasCheckedOut ? const Color(0xFF64748B) : const Color(0xFF9CC70A), size: 18),
                          const SizedBox(width: 6),
                          Text(
                            hasCheckedOut ? '✓ Day Completed' : '✓ Attendance Started',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF414A51), fontSize: 13),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: (hasCheckedOut ? const Color(0xFF64748B) : const Color(0xFF9CC70A)).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              hasCheckedOut ? '⚪ Checked Out' : '🟢 Working',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: hasCheckedOut ? const Color(0xFF64748B) : const Color(0xFF414A51),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Time', style: TextStyle(fontSize: 12, color: Colors.grey)),
                          Text(startTime, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      InkWell(
                        onTap: () => _openMap(lat, lng, address: locationName),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Location', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                  Text('📍 $locationName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, decoration: TextDecoration.underline)),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Latitude', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                  Text(lat.toStringAsFixed(4), style: const TextStyle(fontSize: 12, color: Color(0xFF414A51), fontWeight: FontWeight.bold)),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Longitude', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                  Text(lng.toStringAsFixed(4), style: const TextStyle(fontSize: 12, color: Color(0xFF414A51), fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Work Time', style: TextStyle(fontSize: 12, color: Colors.grey)),
                          Text(workTimeStr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF9CC70A))),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ] else ...[
                Text(
                  statusText,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF9CC70A),
                    foregroundColor: const Color(0xFF414A51),
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: (_saving || hasCheckedOut) ? null : _openCaptureForm,
                  icon: const Icon(Icons.fingerprint, size: 22),
                  label: const Text(
                    'Capture attendance',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: hasCheckedOut ? const Color(0xFF94A3B8) : const Color(0xFF414A51),
                    side: BorderSide(color: hasCheckedOut ? const Color(0xFFE2E8F0) : const Color(0xFFCBD5E1)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: (_saving || hasCheckedOut) ? null : () => _openCheckoutAndSave(employee),
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF414A51)),
                        )
                      : Icon(hasCheckedOut ? Icons.check_circle_outline : Icons.logout, size: 20),
                  label: Text(
                    _saving
                        ? 'Checking out...'
                        : (hasCheckedOut ? 'Checked Out for the day' : 'Check Out for the day'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: hasCheckedOut ? const Color(0xFF94A3B8) : const Color(0xFF414A51),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Tooltip: capture the image to take attendance.',
                style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFC62828),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => _confirmRemoveAttendance(visits),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text(
                    'Remove attendance',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCaptureCard(Employee employee) {
    return Container(
      key: _captureCardKey,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.photo_camera_outlined, color: AppColors.active),
              const SizedBox(width: 8),
              const Text(
                'Site Visit Form',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => setState(() => _showVisitForm = false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Searchable Project Code Selector
          Consumer(
            builder: (context, ref, _) {
              final projectsAsync = ref.watch(projectsStreamProvider);
              final projects = projectsAsync.valueOrNull ?? [];
              final selectedP = _selectedProjectCode != null
                  ? projects.where((p) => p.projectCode == _selectedProjectCode).firstOrNull
                  : null;

              return InkWell(
                onTap: () async {
                  final picked = await ProjectPickerDialog.show(
                    context,
                    projects: projects,
                    selectedProjectCode: _selectedProjectCode,
                  );
                  if (picked != null) {
                    setState(() {
                      _selectedProjectCode = picked.projectCode;
                      _selectedProjectId = picked.id;
                      if (_siteController.text.trim().isEmpty && picked.place.isNotEmpty) {
                        _siteController.text = picked.place;
                      }
                    });
                  }
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _selectedProjectCode != null ? const Color(0xFF9CC70A) : const Color(0xFFCBD5E1),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 18,
                              color: _selectedProjectCode != null ? const Color(0xFF9CC70A) : const Color(0xFF94A3B8),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                selectedP != null
                                    ? '${selectedP.projectCode}${selectedP.clientName.isNotEmpty ? ' (${selectedP.clientName})' : ''}'
                                    : (_selectedProjectCode ?? 'Search & Select Project Code *'),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: _selectedProjectCode != null ? FontWeight.bold : FontWeight.normal,
                                  color: _selectedProjectCode != null ? const Color(0xFF414A51) : const Color(0xFF94A3B8),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, color: Color(0xFF64748B)),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _siteController,
            decoration: const InputDecoration(
              labelText: 'Site name *',
              prefixIcon: Icon(Icons.location_on_outlined),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _notesController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Notes',
              prefixIcon: Icon(Icons.notes_outlined),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.active,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _saving ? null : () => _openCameraAndSave(employee),
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(_saving ? 'Saving...' : 'Open Camera'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCalendar(List<LeaveRequest> leaveRequests, List<SiteVisitRecord> allVisits) {
    final year = _focusedMonth.year;
    final month = _focusedMonth.month;
    final firstDay = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final startWeekday = firstDay.weekday % 7;
    final totalGridCells = ((startWeekday + daysInMonth) / 7).ceil() * 7;
    final todayKey = _formatKey(DateTime.now());
    final leaveDates = <String>{};
    for (final leave in leaveRequests) {
      final start = _parseDateKey(leave.fromDate);
      final end = _parseDateKey(leave.toDate);
      if (start == null || end == null) continue;
      var cursor = DateTime(start.year, start.month, start.day);
      final last = DateTime(end.year, end.month, end.day);
      while (!cursor.isAfter(last)) {
        leaveDates.add(_formatKey(cursor));
        cursor = cursor.add(const Duration(days: 1));
      }
    }
    final visitsByDate = <String, List<SiteVisitRecord>>{};
    for (final visit in allVisits) {
      visitsByDate.putIfAbsent(visit.visitDate, () => []).add(visit);
    }
    for (final list in visitsByDate.values) {
      list.sort((a, b) => a.visitTime.compareTo(b.visitTime));
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => setState(() => _focusedMonth = DateTime(year, month - 1, 1)),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    DateFormat('MMMM yyyy').format(_focusedMonth),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _focusedMonth = DateTime(year, month + 1, 1)),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
                .map(
                  (d) => Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalGridCells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 1.0,
            ),
            itemBuilder: (context, index) {
              final dayNumber = index - startWeekday + 1;
              if (dayNumber < 1 || dayNumber > daysInMonth) {
                return const SizedBox.shrink();
              }

              final date = DateTime(year, month, dayNumber);
              final key = _formatKey(date);
              final isToday = key == todayKey;
              final isLeave = leaveDates.contains(key);
              final visitCount = visitsByDate[key]?.length ?? 0;

              Color? bg;
              if (isLeave) {
                bg = const Color(0xFFE53935);
              } else if (visitCount > 0) {
                bg = visitCount > 1 ? const Color(0xFF414A51) : const Color(0xFF2E7D32);
              } else if (isToday) {
                bg = const Color(0xFFD6ECFF);
              }

              return GestureDetector(
                onTap: () => setState(() => _selectedDate = date),
                child: Container(
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(8),
                    border: isToday && bg == null
                        ? Border.all(color: AppColors.active, width: 1.5)
                        : isLeave
                            ? Border.all(color: const Color(0xFFE53935), width: 1.2)
                            : null,
                  ),
                  child: Stack(
                    children: [
                      Center(
                        child: Text(
                          '$dayNumber',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isLeave || visitCount > 0 || isToday ? FontWeight.bold : FontWeight.w500,
                            color: visitCount > 0 || isLeave ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      if (visitCount > 0)
                        Positioned(
                          right: 3,
                          bottom: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$visitCount',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: bg == const Color(0xFF414A51) ? const Color(0xFF414A51) : const Color(0xFF2E7D32),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                _legend(const Color(0xFFD6ECFF), 'Today'),
                _legend(const Color(0xFFE53935), 'Leave'),
                _legend(const Color(0xFF2E7D32), 'Present'),
                _legend(const Color(0xFF414A51), 'Late'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedDaySection(AsyncValue<List<SiteVisitRecord>> selectedVisitsAsync) {
    final title = DateFormat('EEEE, dd MMMM yyyy').format(_selectedDate);
    final isToday = _formatKey(_selectedDate) == _formatKey(DateTime.now());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Day Records',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                isToday ? 'Today' : DateFormat('dd MMM yyyy').format(_selectedDate),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF414A51)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          title,
          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 12),
        selectedVisitsAsync.when(
          loading: () => _cardShell(const Center(child: CircularProgressIndicator(color: Color(0xFF9CC70A)))),
          error: (e, _) => _cardShell(Text('Error loading visits: $e')),
          data: (visits) {
            if (visits.isEmpty) {
              return _cardShell(
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: Text('No site visit records for this day.', style: TextStyle(color: Color(0xFF64748B))),
                  ),
                ),
              );
            }
            return Column(children: visits.map((visit) => _buildVisitTile(visit)).toList());
          },
        ),
      ],
    );
  }

  Widget _buildVisitTile(SiteVisitRecord visit) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openPhotoViewer(context, visit.photoUrl),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 56,
                height: 56,
                color: const Color(0xFFF1F5F9),
                child: visit.photoUrl.isEmpty
                    ? const Icon(Icons.image_outlined, color: AppColors.textSecondary)
                    : SmartNetworkImage(
                        url: visit.photoUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_) => const Icon(Icons.broken_image_outlined, color: AppColors.textSecondary),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  visit.siteName,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
                if (visit.projectCode != null && visit.projectCode!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF9CC70A).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFF9CC70A).withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.folder_outlined, size: 11, color: Color(0xFF414A51)),
                        const SizedBox(width: 4),
                        Text(
                          visit.projectCode!,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF414A51)),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  visit.notes.isEmpty ? 'No notes added' : visit.notes,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.schedule_outlined, size: 14, color: AppColors.textSecondary),
                    const SizedBox(width: 4),
                    Text(
                      visit.visitTime,
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: () => _openMap(visit.latitude, visit.longitude, address: visit.address),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.map_outlined, size: 14, color: Color(0xFF9CC70A)),
                              const SizedBox(width: 3),
                              Flexible(
                                child: Text(
                                  (visit.latitude != 0.0 || visit.longitude != 0.0)
                                      ? '${visit.latitude.toStringAsFixed(5)}, ${visit.longitude.toStringAsFixed(5)}'
                                      : (visit.address.isNotEmpty ? visit.address : 'No Geo Data'),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF414A51),
                                    fontWeight: FontWeight.bold,
                                    decoration: TextDecoration.underline,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeaveTab(Employee currentEmp, AsyncValue<List<LeaveRequest>> userLeaveRequestsAsync) {
    return userLeaveRequestsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator(color: Color(0xFF9CC70A))),
      error: (e, _) => Center(child: Text('Error loading leave requests: $e')),
      data: (requests) {
        final filteredRequests = _getFilteredRequests(requests);
        final totalRequests = requests.length;
        final pendingCount = requests.where((r) => r.status == 'Pending').length;
        final approvedCount = requests.where((r) => r.status == 'Approved').length;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _buildLeaveStatCard(
                      'Total Requests',
                      '$totalRequests',
                      Icons.folder_outlined,
                      const Color(0xFF0288D1),
                      const Color(0xFFE1F5FE),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildLeaveStatCard(
                      'Pending Requests',
                      '$pendingCount',
                      Icons.hourglass_top_outlined,
                      const Color(0xFFE65100),
                      const Color(0xFFFFF3E0),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _buildLeaveStatCard(
                      'Approved Leaves',
                      '$approvedCount',
                      Icons.check_circle_outline,
                      const Color(0xFF2E7D32),
                      const Color(0xFFE8F5E9),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(child: SizedBox.shrink()),
                ],
              ),
              const SizedBox(height: 24),

              LayoutBuilder(
                builder: (context, constraints) {
                  final isCompact = constraints.maxWidth < 460;
                  if (isCompact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'My Leave Requests',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF414A51),
                                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () => Navigator.of(context, rootNavigator: true).push(
                                  MaterialPageRoute(
                                    builder: (context) => MyLeaveRequestsPage(currentEmp: currentEmp),
                                  ),
                                ),
                                icon: const Icon(Icons.list_alt, size: 16, color: Color(0xFF414A51)),
                                label: const Text(
                                  'My Requests',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF9CC70A),
                                  foregroundColor: const Color(0xFF414A51),
                                  elevation: 1,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () => _showApplyLeaveDialog(currentEmp),
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text(
                                  'Apply Leave',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  }

                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'My Leave Requests',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                      ),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF414A51),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () => Navigator.of(context, rootNavigator: true).push(
                              MaterialPageRoute(
                                builder: (context) => MyLeaveRequestsPage(currentEmp: currentEmp),
                              ),
                            ),
                            icon: const Icon(Icons.list_alt, size: 16, color: Color(0xFF414A51)),
                            label: const Text(
                              'My Requests',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF9CC70A),
                              foregroundColor: const Color(0xFF414A51),
                              elevation: 1,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () => _showApplyLeaveDialog(currentEmp),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text(
                              'Apply Leave',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),

              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _statusFilter,
                          isDense: true,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF414A51)),
                          items: ['All', 'Pending', 'Approved', 'Denied', 'Cancelled'].map((st) {
                            return DropdownMenuItem(
                              value: st,
                              child: Text(st == 'All' ? 'All Status' : st),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _statusFilter = val);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF414A51),
                        side: BorderSide(
                          color: (_filterFromDate != null || _filterToDate != null)
                              ? const Color(0xFF9CC70A)
                              : const Color(0xFFCBD5E1),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      onPressed: _showDateFilterBottomSheet,
                      icon: const Icon(Icons.calendar_today_outlined, size: 14),
                      label: Text(
                        (_filterFromDate != null || _filterToDate != null)
                            ? 'Date Filter Active'
                            : 'Date',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF414A51),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      onPressed: _showAdvancedFiltersBottomSheet,
                      icon: const Icon(Icons.tune_outlined, size: 14),
                      label: const Text('Filters', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Showing ${filteredRequests.length} requests',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                  ),
                  if (_statusFilter != 'All' || _requestTypeFilter != 'All' || _leaveTypeFilter != 'All' || _filterFromDate != null || _filterToDate != null)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _statusFilter = 'All';
                          _requestTypeFilter = 'All';
                          _leaveTypeFilter = 'All';
                          _filterFromDate = null;
                          _filterToDate = null;
                        });
                      },
                      child: const Text(
                        'Reset Filters',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0288D1)),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),

              if (filteredRequests.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Column(
                    children: [
                      Icon(Icons.inbox_outlined, size: 40, color: Color(0xFF94A3B8)),
                      SizedBox(height: 12),
                      Text('No leave requests match your criteria.', style: TextStyle(color: Color(0xFF64748B))),
                    ],
                  ),
                )
              else
                Column(
                  children: filteredRequests.map((req) => _buildLeaveActivityCard(req, currentEmp)).toList(),
                ),
            ],
          ),
        );
      },
    );
  }

  List<LeaveRequest> _getFilteredRequests(List<LeaveRequest> requests) {
    return requests.where((req) {
      if (_statusFilter != 'All' && req.status.toLowerCase() != _statusFilter.toLowerCase()) {
        return false;
      }
      final isPerm = req.leaveType.toLowerCase().startsWith('permission');
      if (_requestTypeFilter == 'Leave' && isPerm) return false;
      if (_requestTypeFilter == 'Permission' && !isPerm) return false;
      if (_leaveTypeFilter != 'All' && !req.leaveType.toLowerCase().contains(_leaveTypeFilter.toLowerCase())) {
        return false;
      }
      if (_filterFromDate != null || _filterToDate != null) {
        final reqFrom = _parseDateKey(req.fromDate);
        final reqTo = _parseDateKey(req.toDate) ?? reqFrom;
        if (reqFrom != null && reqTo != null) {
          if (_filterFromDate != null && reqTo.isBefore(_filterFromDate!)) return false;
          if (_filterToDate != null && reqFrom.isAfter(_filterToDate!)) return false;
        }
      }
      return true;
    }).toList();
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'approved':
        return const Color(0xFF2E7D32);
      case 'pending':
        return const Color(0xFFE65100);
      case 'denied':
      case 'rejected':
        return const Color(0xFFC62828);
      default:
        return const Color(0xFF414A51);
    }
  }

  String _formatDateStr(String dateStr) {
    if (dateStr.isEmpty) return 'N/A';
    try {
      final isoDate = DateTime.tryParse(dateStr);
      if (isoDate != null) return DateFormat('dd MMM yyyy').format(isoDate);
      final parts = dateStr.split('-');
      if (parts.length == 3) {
        if (parts[0].length == 4) {
          return DateFormat('dd MMM yyyy').format(DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2])));
        } else {
          return DateFormat('dd MMM yyyy').format(DateTime(int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0])));
        }
      }
    } catch (_) {}
    return dateStr;
  }

  String _formatDurationDisplay(LeaveRequest req) {
    if (req.leaveType.toLowerCase().startsWith('permission')) {
      if (req.leaveType.contains('(') && req.leaveType.contains(')')) {
        final timePart = req.leaveType.substring(req.leaveType.indexOf('(') + 1, req.leaveType.indexOf(')'));
        return 'Permission ($timePart)';
      }
      final hours = req.numDays * 8.0;
      if (hours > 0) {
        final h = hours.floor();
        final m = ((hours - h) * 60).round();
        if (h > 0 && m > 0) return '$h Hr $m Mins';
        if (h > 0) return '$h Hour${h > 1 ? 's' : ''}';
        return '$m Mins';
      }
      return 'Permission';
    }
    final isWhole = (req.numDays == req.numDays.roundToDouble());
    final daysStr = isWhole ? req.numDays.toInt().toString() : req.numDays.toStringAsFixed(1);
    return '$daysStr Day${req.numDays == 1.0 ? '' : 's'}';
  }

  Widget _buildLeaveStatCard(String title, String countStr, IconData icon, Color iconColor, Color iconBg) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Text(countStr, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF1E293B))),
        ],
      ),
    );
  }

  Widget _buildLeaveActivityCard(LeaveRequest req, Employee currentEmp) {
    final isPending = req.status.toLowerCase() == 'pending';
    final statusColor = _getStatusColor(req.status);
    final isPermission = req.leaveType.toLowerCase().startsWith('permission');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isPermission
                      ? const Color(0xFF3B82F6).withValues(alpha: 0.12)
                      : const Color(0xFF9CC70A).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isPermission ? Icons.access_time : Icons.event_note,
                  size: 18,
                  color: isPermission ? const Color(0xFF2563EB) : const Color(0xFF414A51),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req.leaveType,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF1E293B)),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Submitted: ${_formatDateStr(req.createdAt)}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      req.status,
                      style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (isPending)
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(4),
                      icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF0288D1)),
                      tooltip: 'Edit Request',
                      onPressed: () => _showApplyLeaveDialog(currentEmp, existingRequest: req),
                    )
                  else
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(4),
                      icon: const Icon(Icons.visibility_outlined, size: 18, color: Color(0xFF64748B)),
                      tooltip: 'View Details',
                      onPressed: () => _showViewLeaveDialog(req),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${_formatDateStr(req.fromDate)} → ${_formatDateStr(req.toDate)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF475569)),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatDurationDisplay(req),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: isPermission ? const Color(0xFF2563EB) : const Color(0xFF9CC70A),
                ),
              ),
            ],
          ),
          if (req.reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Reason: ${req.reason}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  void _showViewLeaveDialog(LeaveRequest req) {
    final statusColor = _getStatusColor(req.status);

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  req.leaveType,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF1E293B)),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  req.status,
                  style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow('Submitted On', _formatDateStr(req.createdAt)),
                  const SizedBox(height: 12),
                  _detailRow('Date Range', '${_formatDateStr(req.fromDate)} → ${_formatDateStr(req.toDate)}'),
                  const SizedBox(height: 12),
                  _detailRow('Duration', _formatDurationDisplay(req)),
                  const SizedBox(height: 12),
                  _detailRow('Reason', req.reason.isNotEmpty ? req.reason : 'N/A'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Close', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF414A51))),
            ),
          ],
        );
      },
    );
  }

  Widget _detailRow(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
      ],
    );
  }

  void _showDateFilterBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              padding: const EdgeInsets.all(20),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Filter by Date',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                        onPressed: () => Navigator.pop(sheetCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF9CC70A),
                            foregroundColor: const Color(0xFF414A51),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () {
                            setState(() {});
                            Navigator.pop(sheetCtx);
                          },
                          child: const Text('Apply Filter', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showAdvancedFiltersBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              padding: const EdgeInsets.all(20),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Filters',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                        onPressed: () => Navigator.pop(sheetCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF9CC70A),
                      foregroundColor: const Color(0xFF414A51),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () {
                      setState(() {});
                      Navigator.pop(sheetCtx);
                    },
                    child: const Text('Apply', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showApplyLeaveDialog(Employee currentEmp, {LeaveRequest? existingRequest}) {
    final isEditing = existingRequest != null;
    final reasonController = TextEditingController(text: isEditing ? existingRequest.reason : '');
    final leaveTypesAsync = ref.read(leaveTypesProvider);
    LeaveType? selectedType;
    if (isEditing) {
      leaveTypesAsync.whenData((types) {
        selectedType = types.where((t) => t.name == existingRequest.leaveType).firstOrNull;
      });
    }

    DateTime fromDate = isEditing
        ? (_parseDateKey(existingRequest.fromDate) ?? DateTime.now())
        : DateTime.now();
    DateTime toDate = isEditing
        ? (_parseDateKey(existingRequest.toDate) ?? DateTime.now())
        : DateTime.now();
    bool submitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text(
                isEditing ? 'Edit Leave Request' : 'Request for Leave',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF1E293B)),
              ),
              content: SingleChildScrollView(
                child: SizedBox(
                  width: 400,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      leaveTypesAsync.when(
                        loading: () => const CircularProgressIndicator(),
                        error: (e, _) => Text('Error loading leave types: $e'),
                        data: (types) => DropdownButtonFormField<LeaveType>(
                          value: selectedType,
                          decoration: const InputDecoration(
                            labelText: 'Leave Type',
                            border: OutlineInputBorder(),
                          ),
                          items: types.map((t) => DropdownMenuItem(value: t, child: Text(t.name))).toList(),
                          onChanged: (val) => setDialogState(() => selectedType = val),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: reasonController,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Reason',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF9CC70A),
                    foregroundColor: const Color(0xFF414A51),
                  ),
                  onPressed: submitting
                      ? null
                      : () async {
                          if (selectedType == null) return;
                          setDialogState(() => submitting = true);
                          final repo = ref.read(leaveRepositoryProvider);
                          final nowStr = DateTime.now().toIso8601String();
                          final fromStr = DateFormat('yyyy-MM-dd').format(fromDate);
                          final toStr = DateFormat('yyyy-MM-dd').format(toDate);

                          if (isEditing) {
                            final updated = LeaveRequest(
                              id: existingRequest.id,
                              employeeId: currentEmp.id,
                              employeeName: currentEmp.fullName,
                              employeeCustomId: currentEmp.employeeId,
                              leaveType: selectedType!.name,
                              fromDate: fromStr,
                              toDate: toStr,
                              reason: reasonController.text.trim(),
                              status: 'Pending',
                              createdAt: existingRequest.createdAt,
                              numDays: toDate.difference(fromDate).inDays + 1.0,
                            );
                            await repo.updateLeaveRequest(updated);
                          } else {
                            final newReq = LeaveRequest(
                              id: 0,
                              employeeId: currentEmp.id,
                              employeeName: currentEmp.fullName,
                              employeeCustomId: currentEmp.employeeId,
                              leaveType: selectedType!.name,
                              fromDate: fromStr,
                              toDate: toStr,
                              reason: reasonController.text.trim(),
                              status: 'Pending',
                              createdAt: nowStr,
                              numDays: toDate.difference(fromDate).inDays + 1.0,
                            );
                            await repo.submitLeaveRequest(newReq);
                          }

                          ref.invalidate(leaveRequestsProvider(currentEmp.id));
                          if (mounted) Navigator.pop(dialogCtx);
                        },
                  child: Text(submitting ? 'Submitting...' : (isEditing ? 'Update' : 'Submit')),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
