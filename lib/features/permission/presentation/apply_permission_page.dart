import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../leave/providers/leave_providers.dart';
import '../../employee/providers/employee_providers.dart';
import '../domain/permission_enums.dart';
import '../domain/permission_request.dart';
import '../providers/permission_providers.dart';
import 'apply_emergency_permission_page.dart';

class ApplyPermissionPage extends ConsumerStatefulWidget {
  const ApplyPermissionPage({
    super.key,
    this.initialFromTime,
    this.initialToTime,
  });

  final TimeOfDay? initialFromTime;
  final TimeOfDay? initialToTime;

  static const Color primaryGreen = Color(0xFF9CC70A);
  static const Color darkNeutral = Color(0xFF414A51);

  @override
  ConsumerState<ApplyPermissionPage> createState() =>
      _ApplyPermissionPageState();
}

class _ApplyPermissionPageState extends ConsumerState<ApplyPermissionPage> {
  final _formKey = GlobalKey<FormState>();

  DateTime _selectedDate = DateTime.now();
  PermissionType _selectedType = PermissionType.lateArrival;
  TimeOfDay _fromTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _toTime = const TimeOfDay(hour: 9, minute: 30);
  final _reasonController = TextEditingController();

  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialFromTime != null) {
      _fromTime = widget.initialFromTime!;
    }
    if (widget.initialToTime != null) {
      _toTime = widget.initialToTime!;
    }
    if (widget.initialFromTime == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final emp = ref.read(currentEmployeeProvider);
        if (emp != null && emp.inTime.isNotEmpty) {
          final tod = _parseTimeOfDay(emp.inTime);
          if (tod != null) {
            setState(() {
              _fromTime = tod;
              _toTime = _addMinutes(tod, 30);
            });
          }
        }
      });
    }
  }

  TimeOfDay? _parseTimeOfDay(String str) {
    try {
      final clean = str.trim();
      final isPm = clean.toUpperCase().contains('PM');
      final isAm = clean.toUpperCase().contains('AM');
      final digits = clean.replaceAll(RegExp(r'[^0-9:]'), '');
      final parts = digits.split(':');
      if (parts.length == 2) {
        int h = int.parse(parts[0]);
        int m = int.parse(parts[1]);
        if (isPm && h < 12) h += 12;
        if (isAm && h == 12) h = 0;
        return TimeOfDay(hour: h, minute: m);
      }
    } catch (_) {}
    return null;
  }

  TimeOfDay _addMinutes(TimeOfDay tod, int mins) {
    final total = tod.hour * 60 + tod.minute + mins;
    return TimeOfDay(hour: (total ~/ 60) % 24, minute: total % 60);
  }

  int get _durationMinutes {
    final startMinutes = _fromTime.hour * 60 + _fromTime.minute;
    final endMinutes = _toTime.hour * 60 + _toTime.minute;
    final diff = endMinutes - startMinutes;
    return diff > 0 ? diff : 0;
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 60)),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  Future<void> _pickFromTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _fromTime,
    );
    if (picked != null) {
      setState(() {
        _fromTime = picked;
        // Auto set toTime 30 mins after fromTime if toTime <= fromTime
        final fromMins = _fromTime.hour * 60 + _fromTime.minute;
        final toMins = _toTime.hour * 60 + _toTime.minute;
        if (toMins <= fromMins) {
          final newToMins = fromMins + 30;
          _toTime = TimeOfDay(
            hour: (newToMins ~/ 60) % 24,
            minute: newToMins % 60,
          );
        }
      });
    }
  }

  Future<void> _pickToTime() async {
    final fromMins = _fromTime.hour * 60 + _fromTime.minute;
    TimeOfDay initial = _toTime;
    final toMins = _toTime.hour * 60 + _toTime.minute;
    if (toMins <= fromMins) {
      initial = _addMinutes(_fromTime, 30);
    }

    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked != null) {
      TimeOfDay adjusted = picked;
      // If user selected 12:00 AM after a morning fromTime (e.g. 10:00 AM), they meant 12:00 PM (Noon)
      if (picked.hour == 0 && _fromTime.hour >= 6 && _fromTime.hour <= 12) {
        adjusted = TimeOfDay(hour: 12, minute: picked.minute);
      }
      setState(() {
        _toTime = adjusted;
      });
    }
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;

    if (_durationMinutes <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('To Time must be later than From Time'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final emp = ref.read(currentEmployeeProvider);
    final employeeId = emp?.id ?? 1;
    final repo = ref.read(permissionRepositoryProvider);

    // Consecutive Days Validation Check
    final allRequests = await repo.getEmployeeRequests(
      employeeId,
      employeeUuid: emp?.employeeUuid,
      employeeCode: emp?.employeeId,
    );
    final selDay = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
    for (final ex in allRequests) {
      if (ex.status == PermissionStatus.rejected || ex.status == PermissionStatus.cancelled) continue;
      final exDay = DateTime(ex.date.year, ex.date.month, ex.date.day);
      if (selDay.difference(exDay).inDays.abs() == 1) {
        final dateStr = DateFormat('dd MMM yyyy').format(ex.date);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permissions cannot be taken on consecutive days. You already have a permission on $dateStr.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
    }

    final balance = await repo.getPermissionBalance(
      employeeId,
      _selectedDate,
      employeeUuid: emp?.employeeUuid,
      employeeCode: emp?.employeeId,
    );

    // Validation Check: Does request exceed today's remaining or monthly remaining?
    if (_durationMinutes > balance.todayRemainingMinutes ||
        _durationMinutes > balance.monthlyRemainingMinutes) {
      if (!mounted) return;
      _showEmergencyExceededDialog(balance);
      return;
    }

    // Normal Submission
    setState(() {
      _isSubmitting = true;
    });

    try {
      final req = PermissionRequest(
        employeeId: employeeId,
        employeeUuid: emp?.employeeUuid ?? '',
        employeeName: '${emp?.firstName ?? ""} ${emp?.lastName ?? ""}'.trim(),
        employeeCode: emp?.employeeId ?? '',
        department: emp?.department ?? '',
        date: _selectedDate,
        fromTime: _fromTime.format(context),
        toTime: _toTime.format(context),
        durationMinutes: _durationMinutes,
        permissionType: _selectedType,
        reason: _reasonController.text.trim(),
        status: PermissionStatus.pending,
        submittedAt: DateTime.now(),
      );

      await repo.submitRequest(req);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Permission request submitted successfully'),
          backgroundColor: ApplyPermissionPage.primaryGreen,
        ),
      );
      context.go('/permission');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to submit: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  void _showCompanyRulesDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.info_outline, color: ApplyPermissionPage.primaryGreen, size: 24),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Company Permission Rules',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ruleItem('1. Daily Allowance', 'Maximum 2.0 Hours (120 minutes) per day. Applying on any day automatically exhausts the full 2-hour daily quota.'),
              _ruleItem('2. Monthly Allowance', 'Maximum 6.0 Hours (360 minutes) per month (up to 3 permissions per month).'),
              _ruleItem('3. No Consecutive Days', 'Employees are not permitted to take permissions on consecutive days (e.g., permission on Sep 1st means eligible again on Sep 3rd).'),
              _ruleItem('4. Approval Required', 'All normal permissions require Manager / Admin approval.'),
              _ruleItem('5. Emergency Exception', 'Requests exceeding standard allowances can be submitted as Emergency Requests for Admin review.'),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: ApplyPermissionPage.primaryGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got It', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _ruleItem(String title, String description) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF1E293B)),
          ),
          const SizedBox(height: 2),
          Text(
            description,
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.3),
          ),
        ],
      ),
    );
  }

  void _showEmergencyExceededDialog(balance) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        actionsPadding: const EdgeInsets.all(16),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 26),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Allowance Exceeded',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.info_outline, color: Colors.orange, size: 22),
              tooltip: 'Company Permission Rules',
              onPressed: () => _showCompanyRulesDialog(context),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Your request exceeds your normal permission allowance.',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• Requested: $_durationMinutes mins',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey.shade800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '• Today remaining: ${balance.todayRemainingMinutes} mins',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '• Month remaining: ${balance.monthlyRemainingMinutes} mins',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'If this is an emergency, you can submit an Emergency Exception Request for Admin review.',
              style: TextStyle(
                fontSize: 13,
                color: ApplyPermissionPage.darkNeutral,
              ),
            ),
          ],
        ),
        actions: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  context.go(
                    '/permission/emergency',
                    extra: {
                      'date': _selectedDate,
                      'fromTime': _fromTime,
                      'toTime': _toTime,
                      'type': _selectedType,
                    },
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange.shade800,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Request Emergency Exception',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  'Cancel',
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final emp = ref.watch(currentEmployeeProvider);
    final employeeId = emp?.id ?? 1;
    final balanceAsync = ref.watch(
      employeePermissionBalanceProvider(employeeId),
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Balance Indicator Banner
              balanceAsync.maybeWhen(
                data: (bal) => Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_outlined,
                        color: ApplyPermissionPage.primaryGreen,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Today's Remaining: ${bal.todayRemainingMinutes} min",
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: ApplyPermissionPage.darkNeutral,
                              ),
                            ),
                            Text(
                              "Monthly Remaining: ${bal.monthlyRemainingFormatted}",
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.info_outline,
                          color: ApplyPermissionPage.primaryGreen,
                        ),
                        tooltip: 'Company Permission Rules',
                        onPressed: () => _showCompanyRulesDialog(context),
                      ),
                    ],
                  ),
                ),
                orElse: () => const SizedBox.shrink(),
              ),
              const SizedBox(height: 20),

              // Date Selection
              const Text(
                'Date',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: ApplyPermissionPage.darkNeutral,
                ),
              ),
              const SizedBox(height: 8),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        DateFormat('dd MMM yyyy (EEEE)').format(_selectedDate),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ApplyPermissionPage.darkNeutral,
                        ),
                      ),
                      const Icon(
                        Icons.calendar_today,
                        size: 18,
                        color: ApplyPermissionPage.darkNeutral,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Permission Type Selection
              const Text(
                'Permission Type',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: ApplyPermissionPage.darkNeutral,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<PermissionType>(
                    value: _selectedType,
                    isExpanded: true,
                    items: PermissionType.values.map((type) {
                      return DropdownMenuItem<PermissionType>(
                        value: type,
                        child: Text(type.label),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedType = val;
                        });
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Time Selection (From & To)
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'From Time',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: ApplyPermissionPage.darkNeutral,
                          ),
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: _pickFromTime,
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _fromTime.format(context),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: ApplyPermissionPage.darkNeutral,
                                  ),
                                ),
                                const Icon(
                                  Icons.access_time,
                                  size: 18,
                                  color: ApplyPermissionPage.darkNeutral,
                                ),
                              ],
                            ),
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
                        const Text(
                          'To Time',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: ApplyPermissionPage.darkNeutral,
                          ),
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: _pickToTime,
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _toTime.format(context),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: ApplyPermissionPage.darkNeutral,
                                  ),
                                ),
                                const Icon(
                                  Icons.access_time,
                                  size: 18,
                                  color: ApplyPermissionPage.darkNeutral,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Duration Badge Display
              Builder(
                builder: (context) {
                  final startMins = _fromTime.hour * 60 + _fromTime.minute;
                  final endMins = _toTime.hour * 60 + _toTime.minute;
                  final isInvalidOrder = endMins <= startMins;

                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isInvalidOrder
                          ? Colors.orange.shade50
                          : ApplyPermissionPage.primaryGreen.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: isInvalidOrder ? Border.all(color: Colors.orange.shade300) : null,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          isInvalidOrder ? Icons.warning_amber_rounded : Icons.timer_outlined,
                          color: isInvalidOrder ? Colors.orange.shade900 : ApplyPermissionPage.darkNeutral,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isInvalidOrder
                                ? 'Requested Duration: 0 mins (Tip: 12:00 PM is Noon, 12:00 AM is Midnight)'
                                : 'Requested Duration: $_durationMinutes minutes',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isInvalidOrder ? Colors.orange.shade900 : ApplyPermissionPage.darkNeutral,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 20),

              // Reason Text Input
              const Text(
                'Reason',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: ApplyPermissionPage.darkNeutral,
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _reasonController,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: 'Enter mandatory reason for permission...',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: Colors.grey.shade300),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: Colors.grey.shade300),
                  ),
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Please specify reason';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 30),

              // Submit Button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _handleSubmit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ApplyPermissionPage.primaryGreen,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: _isSubmitting
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text(
                          'Submit Permission Request',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
