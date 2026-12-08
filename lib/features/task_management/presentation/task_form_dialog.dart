import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../employee/providers/employee_providers.dart';
import '../domain/task_item.dart';
import '../providers/task_providers.dart';
import '../../attendance/providers/attendance_providers.dart';
import '../../on_duty/providers/on_duty_providers.dart';

class TaskFormDialog extends ConsumerStatefulWidget {
  const TaskFormDialog({
    super.key,
    this.existingTask,
    this.initialAssignedTo,
    this.isSelfAssign = false,
    this.onTaskSaved,
  });

  final TaskItem? existingTask;
  final String? initialAssignedTo;
  final bool isSelfAssign;
  final VoidCallback? onTaskSaved;

  @override
  ConsumerState<TaskFormDialog> createState() => _TaskFormDialogState();
}

class _TaskFormDialogState extends ConsumerState<TaskFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _titleController;
  late TextEditingController _codeController;
  late TextEditingController _customDurationController;
  String? _selectedAssignedTo;
  String _status = 'TODO';
  String _priority = 'MEDIUM';
  String _customDurationUnit = 'HOURS';
  DateTime _createdAt = DateTime.now();
  DateTime _startTime = DateTime.now();
  DateTime? _endTime;

  @override
  void initState() {
    super.initState();
    final task = widget.existingTask;
    _titleController = TextEditingController(text: task?.title ?? '');
    _codeController = TextEditingController(text: task?.projectOrOfficeCode ?? '');
    _selectedAssignedTo = task?.assignedTo ?? widget.initialAssignedTo;
    _status = task?.status ?? 'TODO';
    _priority = task?.priority ?? 'MEDIUM';
    if (task != null && task.priority.toUpperCase() == 'CUSTOM') {
      final hrs = task.slaDurationHours > 0 ? task.slaDurationHours : 1;
      if (hrs >= 24 && hrs % 24 == 0) {
        _customDurationUnit = 'DAYS';
        _customDurationController = TextEditingController(text: '${hrs ~/ 24}');
      } else {
        _customDurationUnit = 'HOURS';
        _customDurationController = TextEditingController(text: '$hrs');
      }
    } else {
      _customDurationController = TextEditingController(text: '1');
    }
    if (task != null) {
      _createdAt = task.createdAt;
      _startTime = task.startTime;
      _endTime = task.endTime;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final nextCode = await ref.read(taskRepositoryProvider).getNextTaskCode();
          if (mounted && _codeController.text.isEmpty) {
            setState(() {
              _codeController.text = nextCode;
            });
          }
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _codeController.dispose();
    _customDurationController.dispose();
    super.dispose();
  }

  int _effectiveSlaHours() {
    if (_priority == 'CUSTOM') {
      final val = int.tryParse(_customDurationController.text.trim()) ?? 1;
      final clamped = val < 1 ? 1 : val;
      return _customDurationUnit == 'DAYS' ? clamped * 24 : clamped;
    }
    return TaskPriority.fromString(_priority).slaHours;
  }

  DateTime _calculateDeadline() {
    return _createdAt.add(Duration(hours: _effectiveSlaHours()));
  }

  Future<void> _saveTask() async {
    if (!_formKey.currentState!.validate()) return;

    final currentEmp = ref.read(currentEmployeeProvider);
    final empIdStr = widget.isSelfAssign
        ? (currentEmp?.employeeId ?? '')
        : (_selectedAssignedTo ?? widget.initialAssignedTo ?? (currentEmp?.employeeId ?? ''));
    final digits = empIdStr.replaceAll(RegExp(r'[^0-9]'), '');
    final empIdInt = int.tryParse(digits) ?? (currentEmp?.id ?? 0);

    if (_status == 'IN_PROGRESS' && empIdInt > 0) {
      final onDutyRepo = ref.read(onDutyRepositoryProvider);
      final activeOD = await onDutyRepo.getActiveAssignmentForEmployee(empIdInt);
      if (activeOD != null && (activeOD.status == 'IN_PROGRESS' || activeOD.status == 'ACTIVE')) {
        _status = 'TODO';
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.info_outline, color: Color(0xFF1D4ED8), size: 24),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Employee Currently On-Duty',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                    ),
                  ),
                ],
              ),
              content: Text(
                'The assigned employee is currently doing On-Duty (${activeOD.odType} - ${activeOD.destination}).\n\nThis task will be saved as TODO so the employee can start it after completing On-Duty.',
                style: const TextStyle(fontSize: 14, color: Color(0xFF334155)),
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF9CC70A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );
        }
      }

      final attendanceRepo = ref.read(attendanceRepositoryProvider);
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final attendanceRecord = await attendanceRepo.getAttendanceRecordForDate(empIdInt, today);

      if (attendanceRecord == null || attendanceRecord.effectiveCheckInTime.trim().isEmpty) {
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 24),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Check In Required',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                    ),
                  ),
                ],
              ),
              content: const Text(
                'The assigned employee must check in before setting task status to In Progress.',
                style: TextStyle(fontSize: 14, color: Color(0xFF334155)),
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF9CC70A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );
        }
        return;
      }

      if (attendanceRecord.checkOutTime.trim().isNotEmpty || attendanceRecord.status == 'Checked Out') {
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 24),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Already Checked Out',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                    ),
                  ),
                ],
              ),
              content: const Text(
                'The assigned employee has already checked out for today. Task status cannot be set to In Progress.',
                style: TextStyle(fontSize: 14, color: Color(0xFF334155)),
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF9CC70A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );
        }
        return;
      }
    }

    final repo = ref.read(taskRepositoryProvider);
    final taskId = widget.existingTask?.id ?? DateTime.now().millisecondsSinceEpoch.toString();
    final effectiveHours = _effectiveSlaHours();
    final deadline = _calculateDeadline();
    final currentEmpName = '${currentEmp?.firstName ?? ""} ${currentEmp?.lastName ?? ""}'.trim();
    final isSelf = widget.isSelfAssign || (empIdStr == currentEmp?.employeeId);

    final assignedBy = widget.existingTask?.assignedBy.isNotEmpty == true
        ? widget.existingTask!.assignedBy
        : (isSelf
            ? (currentEmpName.isNotEmpty ? '$currentEmpName (Self)' : 'Self-Assigned')
            : (currentEmpName.isNotEmpty ? currentEmpName : 'Admin'));

    final task = TaskItem(
      id: taskId,
      title: _titleController.text.trim(),
      projectOrOfficeCode: _codeController.text.trim().toUpperCase(),
      assignedBy: assignedBy,
      assignedTo: empIdStr,
      assignedToUuid: isSelf ? (currentEmp?.employeeUuid ?? '') : (widget.existingTask?.assignedToUuid ?? ''),
      assignedByUuid: widget.existingTask?.assignedByUuid.isNotEmpty == true
          ? widget.existingTask!.assignedByUuid
          : (currentEmp?.employeeUuid ?? ''),
      createdAt: _createdAt,
      startTime: _startTime,
      endTime: _endTime,
      status: _status,
      priority: _priority,
      slaDurationHours: effectiveHours,
      deadline: deadline,
    );

    if (widget.existingTask == null) {
      await repo.createTask(task);
    } else {
      await repo.updateTask(task);
    }

    ref.invalidate(tasksProvider);
    ref.invalidate(taskProjectHoursProvider);

    if (widget.onTaskSaved != null) {
      widget.onTaskSaved!();
    }

    if (mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.existingTask == null
                ? (isSelf ? 'Task self-assigned successfully' : 'Task created successfully')
                : 'Task updated successfully',
          ),
          backgroundColor: const Color(0xFF9CC70A),
        ),
      );
    }
  }

  Color _getPriorityColor(String priority) {
    switch (priority) {
      case 'VERY_HIGH':
        return Colors.red.shade700;
      case 'HIGH':
        return Colors.orange.shade800;
      case 'MEDIUM':
        return Colors.blue.shade700;
      case 'CUSTOM':
        return const Color(0xFF9CC70A);
      case 'LOW':
      default:
        return const Color(0xFF414A51);
    }
  }

  Widget _buildAssigneeField({
    required List<dynamic> employees,
    required dynamic currentEmp,
  }) {
    if (widget.isSelfAssign) {
      final empName = currentEmp != null
          ? '${currentEmp.employeeId} - ${currentEmp.fullName} (Self)'
          : 'Self';
      return TextFormField(
        initialValue: empName,
        readOnly: true,
        decoration: const InputDecoration(
          labelText: 'Assign To',
          border: OutlineInputBorder(),
          prefixIcon: Icon(Icons.person_outline, size: 20),
          suffixIcon: Tooltip(
            message: 'Self-assigned to yourself',
            child: Icon(Icons.lock_outline, size: 18, color: Color(0xFF64748B)),
          ),
          filled: true,
          fillColor: Color(0xFFF1F5F9),
        ),
      );
    }

    return DropdownButtonFormField<String>(
      value: _selectedAssignedTo ?? (currentEmp?.employeeId),
      decoration: const InputDecoration(
        labelText: 'Assign To',
        border: OutlineInputBorder(),
      ),
      items: employees.map(
        (emp) {
          final isSelf = currentEmp != null && emp.id == currentEmp.id;
          final label = isSelf ? '${emp.employeeId} - ${emp.fullName} (Self)' : '${emp.employeeId} - ${emp.fullName}';
          return DropdownMenuItem<String>(
            value: emp.employeeId,
            child: Text(label),
          );
        },
      ).toList(),
      onChanged: (val) => setState(() => _selectedAssignedTo = val),
    );
  }

  @override
  Widget build(BuildContext context) {
    const primaryColor = Color(0xFF9CC70A);
    final employeesAsync = ref.watch(employeesProvider);
    final employees = employeesAsync.valueOrNull ?? [];
    final currentEmp = ref.watch(currentEmployeeProvider);
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;

    final empIdStr = widget.isSelfAssign
        ? (currentEmp?.employeeId ?? '')
        : (_selectedAssignedTo ?? widget.initialAssignedTo ?? (currentEmp?.employeeId ?? ''));
    final digits = empIdStr.replaceAll(RegExp(r'[^0-9]'), '');
    final empIdInt = int.tryParse(digits) ?? (currentEmp?.id ?? 0);
    final activeODAsync = ref.watch(activeOnDutyAssignmentProvider(empIdInt));
    final activeOD = activeODAsync.valueOrNull;
    final isOnDutyRunning = activeOD != null && (activeOD.status == 'IN_PROGRESS' || activeOD.status == 'ACTIVE');

    final deadline = _calculateDeadline();
    final effectiveHours = _effectiveSlaHours();

    final dialogTitle = widget.isSelfAssign
        ? 'Self-Assign Task'
        : (widget.existingTask == null ? 'Create Task Assignment' : 'Edit Task Assignment');

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        width: screenWidth * 0.95,
        padding: EdgeInsets.all(isMobile ? 16 : 24),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: primaryColor.withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              widget.isSelfAssign ? Icons.add_task_rounded : Icons.assignment_turned_in_outlined,
                              color: primaryColor,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              dialogTitle,
                              style: TextStyle(
                                fontSize: isMobile ? 16 : 18,
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFF1E293B),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const Divider(height: 24),
                TextFormField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: 'Task Title *',
                    hintText: 'e.g. Implement Login API & Riverpod state',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) => val == null || val.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 16),
                if (isMobile) ...[
                  TextFormField(
                    controller: _codeController,
                    decoration: const InputDecoration(
                      labelText: 'Project / Office Code *',
                      hintText: 'e.g. PRJ-102, OFFICE-GEN',
                      border: OutlineInputBorder(),
                    ),
                    validator: (val) => val == null || val.trim().isEmpty ? 'Required' : null,
                  ),
                  const SizedBox(height: 16),
                  _buildAssigneeField(employees: employees, currentEmp: currentEmp),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: _priority,
                    decoration: const InputDecoration(
                      labelText: 'Priority (SLA)',
                      border: OutlineInputBorder(),
                    ),
                    items: TaskPriority.values.map((p) {
                      return DropdownMenuItem(
                        value: p.code,
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: _getPriorityColor(p.code),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(p.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _priority = val);
                    },
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: _status,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'TODO', child: Text('TODO')),
                      DropdownMenuItem(value: 'IN_PROGRESS', child: Text('IN_PROGRESS')),
                      DropdownMenuItem(value: 'COMPLETED', child: Text('COMPLETED')),
                    ],
                    onChanged: (val) => setState(() => _status = val ?? 'TODO'),
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _codeController,
                          decoration: const InputDecoration(
                            labelText: 'Project / Office Code *',
                            hintText: 'e.g. PRJ-102, OFFICE-GEN',
                            border: OutlineInputBorder(),
                          ),
                          validator: (val) => val == null || val.trim().isEmpty ? 'Required' : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildAssigneeField(employees: employees, currentEmp: currentEmp),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _priority,
                          decoration: const InputDecoration(
                            labelText: 'Priority (SLA)',
                            border: OutlineInputBorder(),
                          ),
                          items: TaskPriority.values.map((p) {
                            return DropdownMenuItem(
                              value: p.code,
                              child: Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: _getPriorityColor(p.code),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(p.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _priority = val);
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _status,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'TODO', child: Text('TODO')),
                            DropdownMenuItem(value: 'IN_PROGRESS', child: Text('IN_PROGRESS')),
                            DropdownMenuItem(value: 'COMPLETED', child: Text('COMPLETED')),
                          ],
                          onChanged: (val) => setState(() => _status = val ?? 'TODO'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_priority == 'CUSTOM') ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _customDurationController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(
                            labelText: 'Custom Time *',
                            hintText: 'e.g. 2',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                          validator: (val) {
                            if (_priority != 'CUSTOM') return null;
                            final n = int.tryParse(val?.trim() ?? '');
                            if (n == null || n < 1) return 'Enter >= 1';
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _customDurationUnit,
                          decoration: const InputDecoration(
                            labelText: 'Unit',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'HOURS', child: Text('Hours')),
                            DropdownMenuItem(value: 'DAYS', child: Text('Days')),
                          ],
                          onChanged: (val) {
                            if (val != null) setState(() => _customDurationUnit = val);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                // SLA & Deadline Information Preview Card
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.timer_outlined, color: _getPriorityColor(_priority), size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'SLA & Deadline Rules',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: _getPriorityColor(_priority),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Allowed Time: ${effectiveHours >= 24 && effectiveHours % 24 == 0 ? '${effectiveHours ~/ 24} ${effectiveHours ~/ 24 == 1 ? 'day' : 'days'}' : '$effectiveHours ${effectiveHours == 1 ? 'hour' : 'hours'}'}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                          ),
                          Text(
                            'Assigned: ${DateFormat('dd MMM, h:mm a').format(_createdAt)}',
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Target Deadline: ${DateFormat('dd MMM yyyy, h:mm a').format(deadline)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                      ),
                    ],
                  ),
                ),
                if (isOnDutyRunning) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF93C5FD)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, color: Color(0xFF1D4ED8), size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'ℹ️ Notice: Selected employee is currently on On-Duty (${activeOD.odType} - ${activeOD.destination}). This task will be added as TODO so they can start it after completing OD.',
                            style: const TextStyle(fontSize: 12.5, color: Color(0xFF1E40AF), fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 10,
                  children: [
                    if (widget.existingTask != null)
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: Colors.red),
                        onPressed: () async {
                          final repo = ref.read(taskRepositoryProvider);
                          await repo.deleteTask(widget.existingTask!.id);
                          ref.invalidate(tasksProvider);
                          ref.invalidate(taskProjectHoursProvider);
                          if (mounted) {
                            Navigator.pop(context);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Task deleted successfully'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Delete'),
                      )
                    else
                      const SizedBox.shrink(),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primaryColor,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          ),
                          onPressed: _saveTask,
                          child: Text(widget.existingTask == null ? (widget.isSelfAssign ? 'Self-Assign' : 'Create Task') : 'Save Changes'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
