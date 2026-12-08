import '../../attendance/domain/monthly_attendance_result.dart';

class PayrollRecord {
  final int id;
  final int employeeId;
  final String employeeUuid;
  final String employeeCode;
  final String employeeName;
  final String month;
  
  // Attendance metrics
  final int presentDays;
  final int lateDays;
  final int absentDays;
  final int leaveDays;

  // Phase 2C Attendance Result Breakdown
  final int onDutyCount;
  final int weeklyOffCount;
  final int holidayCount;
  final int missingCheckoutCount;
  final int insufficientHoursCount;
  final int totalWorkingDays;
  final double totalRequiredHours;
  final double totalWorkingHours;
  final double totalShortfallHours;
  final double totalOvertimeHours;

  // Aliases for Phase 2C metric naming
  int get presentCount => presentDays;
  int get lateCount => lateDays;
  int get absentCount => absentDays;
  int get onLeaveCount => leaveDays;

  // Employee details at generation time
  final String designation;
  final String department;
  final String emailId;
  final String panNumber;
  final String pfNumber;
  final String esiNumber;
  
  // Bank Details
  final String bankName;
  final String bankAcctNo;
  final String branch;
  final String ifscCode;

  // Standard Earnings
  final double basicPay;
  final double hra;
  final double educationAllowance;
  final double specialAllowance;
  final double travelAllowance;
  final double otherAllowance;
  
  // Additional Earnings / Monthly Inputs
  final double incentive;
  final String carryForward; // e.g. "-"
  final double othersEarning;
  final double cumulativeIncentive;
  final double bonus;
  final double ot;
  
  // Statutory Deductions
  final double pf;
  final double tax; // TDS
  final double esi;
  
  // Other Deductions
  final double lop;
  final double companyLoan;
  final double salaryAdvance;
  final double othersDeduction;
  final double staffWelfareContribution;
  final double greeting;
  
  // Net salary
  final double netSalary;
  
  // Metadata & Payment info
  final String status; // 'Pending', 'Processed', 'Paid'
  final String paymentDate;
  final String paymentMethod; // 'Bank Transfer', 'Cash', 'Cheque'
  final String periodStartDate;
  final String periodEndDate;
  final String processingDate;

  // Additional fields for employee self-service and loan tracing
  final String loanDescription;
  final String advanceDescription;
  final bool isDisputed;
  final String disputeComment;

  const PayrollRecord({
    required this.id,
    required this.employeeId,
    this.employeeUuid = '',
    this.employeeCode = '',
    required this.employeeName,
    required this.month,
    required this.presentDays,
    required this.lateDays,
    required this.absentDays,
    required this.leaveDays,
    this.onDutyCount = 0,
    this.weeklyOffCount = 0,
    this.holidayCount = 0,
    this.missingCheckoutCount = 0,
    this.insufficientHoursCount = 0,
    this.totalWorkingDays = 0,
    this.totalRequiredHours = 0.0,
    this.totalWorkingHours = 0.0,
    this.totalShortfallHours = 0.0,
    this.totalOvertimeHours = 0.0,
    this.designation = '',
    this.department = '',
    this.emailId = '',
    this.panNumber = '',
    this.pfNumber = '',
    this.esiNumber = '',
    this.bankName = '',
    this.bankAcctNo = '',
    this.branch = '',
    this.ifscCode = '',
    required this.basicPay,
    required this.hra,
    required this.educationAllowance,
    required this.specialAllowance,
    this.travelAllowance = 0.0,
    this.otherAllowance = 0.0,
    this.incentive = 0.0,
    this.carryForward = '-',
    this.othersEarning = 0.0,
    this.cumulativeIncentive = 0.0,
    this.bonus = 0.0,
    this.ot = 0.0,
    required this.pf,
    required this.tax,
    this.esi = 0.0,
    this.lop = 0.0,
    this.companyLoan = 0.0,
    this.salaryAdvance = 0.0,
    this.othersDeduction = 0.0,
    this.staffWelfareContribution = 0.0,
    this.greeting = 0.0,
    required this.netSalary,
    required this.status,
    this.paymentDate = '',
    this.paymentMethod = 'Bank Transfer',
    this.periodStartDate = '',
    this.periodEndDate = '',
    this.processingDate = '',
    this.loanDescription = '',
    this.advanceDescription = '',
    this.isDisputed = false,
    this.disputeComment = '',
  });

  PayrollRecord copyWithAttendanceResult(MonthlyAttendanceResult attendance) {
    return copyWith(
      presentDays: attendance.presentCount,
      lateDays: attendance.lateCount,
      absentDays: attendance.absentCount,
      leaveDays: attendance.onLeaveCount,
      onDutyCount: attendance.onDutyCount,
      weeklyOffCount: attendance.weeklyOffCount,
      holidayCount: attendance.holidayCount,
      missingCheckoutCount: attendance.missingCheckoutCount,
      insufficientHoursCount: attendance.insufficientHoursCount,
      totalWorkingDays: attendance.totalWorkingDays,
      totalRequiredHours: attendance.totalRequiredHours,
      totalWorkingHours: attendance.totalWorkingHours,
      totalShortfallHours: attendance.totalShortfallHours,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != 0) 'id': id,
      'employee_id': employeeId,
      if (employeeUuid.isNotEmpty) 'employee_uuid': employeeUuid,
      if (employeeCode.isNotEmpty) 'employee_code': employeeCode,
      'employee_name': employeeName,
      'month': month,
      'present_days': presentDays,
      'late_days': lateDays,
      'absent_days': absentDays,
      'leave_days': leaveDays,
      'present_count': presentDays,
      'late_count': lateDays,
      'absent_count': absentDays,
      'on_leave_count': leaveDays,
      'on_duty_count': onDutyCount,
      'weekly_off_count': weeklyOffCount,
      'holiday_count': holidayCount,
      'missing_checkout_count': missingCheckoutCount,
      'insufficient_hours_count': insufficientHoursCount,
      'total_working_days': totalWorkingDays,
      'total_required_hours': totalRequiredHours,
      'total_working_hours': totalWorkingHours,
      'total_shortfall_hours': totalShortfallHours,
      'total_overtime_hours': totalOvertimeHours,
      'designation': designation,
      'department': department,
      'email_id': emailId,
      'pan_number': panNumber,
      'pf_number': pfNumber,
      'esi_number': esiNumber,
      'bank_name': bankName,
      'bank_acct_no': bankAcctNo,
      'branch': branch,
      'ifsc_code': ifscCode,
      'basic_pay': basicPay,
      'hra': hra,
      'education_allowance': educationAllowance,
      'special_allowance': specialAllowance,
      'travel_allowance': travelAllowance,
      'other_allowance': otherAllowance,
      'incentive': incentive,
      'carry_forward': carryForward,
      'others_earning': othersEarning,
      'cumulative_incentive': cumulativeIncentive,
      'bonus': bonus,
      'ot': ot,
      'pf': pf,
      'tax': tax,
      'esi': esi,
      'lop': lop,
      'company_loan': companyLoan,
      'salary_advance': salaryAdvance,
      'others_deduction': othersDeduction,
      'staff_welfare_contribution': staffWelfareContribution,
      'greeting': greeting,
      'net_salary': netSalary,
      'status': status,
      'payment_date': paymentDate,
      'payment_method': paymentMethod,
      'period_start_date': periodStartDate,
      'period_end_date': periodEndDate,
      'processing_date': processingDate,
      'loan_description': loanDescription,
      'advance_description': advanceDescription,
      'is_disputed': isDisputed ? 1 : 0,
      'dispute_comment': disputeComment,
    };
  }

  factory PayrollRecord.fromMap(Map<String, dynamic> map) {
    return PayrollRecord(
      id: map['id'] as int? ?? 0,
      employeeId: map['employee_id'] as int? ?? 0,
      employeeUuid: map['employee_uuid']?.toString().trim() ?? '',
      employeeCode: (map['employee_code'] ?? '').toString().trim().toUpperCase(),
      employeeName: map['employee_name'] as String? ?? '',
      month: map['month'] as String? ?? '',
      presentDays: map['present_days'] as int? ?? map['present_count'] as int? ?? 0,
      lateDays: map['late_days'] as int? ?? map['late_count'] as int? ?? 0,
      absentDays: map['absent_days'] as int? ?? map['absent_count'] as int? ?? 0,
      leaveDays: map['leave_days'] as int? ?? map['on_leave_count'] as int? ?? 0,
      onDutyCount: map['on_duty_count'] as int? ?? 0,
      weeklyOffCount: map['weekly_off_count'] as int? ?? 0,
      holidayCount: map['holiday_count'] as int? ?? 0,
      missingCheckoutCount: map['missing_checkout_count'] as int? ?? 0,
      insufficientHoursCount: map['insufficient_hours_count'] as int? ?? 0,
      totalWorkingDays: map['total_working_days'] as int? ?? 0,
      totalRequiredHours: (map['total_required_hours'] as num?)?.toDouble() ?? 0.0,
      totalWorkingHours: (map['total_working_hours'] as num?)?.toDouble() ?? 0.0,
      totalShortfallHours: (map['total_shortfall_hours'] as num?)?.toDouble() ?? 0.0,
      totalOvertimeHours: (map['total_overtime_hours'] as num?)?.toDouble() ?? 0.0,
      designation: map['designation'] as String? ?? '',
      department: map['department'] as String? ?? '',
      emailId: map['email_id'] as String? ?? '',
      panNumber: map['pan_number'] as String? ?? '',
      pfNumber: map['pf_number'] as String? ?? '',
      esiNumber: map['esi_number'] as String? ?? '',
      bankName: map['bank_name'] as String? ?? '',
      bankAcctNo: map['bank_acct_no'] as String? ?? '',
      branch: map['branch'] as String? ?? '',
      ifscCode: map['ifsc_code'] as String? ?? '',
      basicPay: (map['basic_pay'] as num?)?.toDouble() ?? 0.0,
      hra: (map['hra'] as num?)?.toDouble() ?? 0.0,
      educationAllowance: (map['education_allowance'] as num?)?.toDouble() ?? 0.0,
      specialAllowance: (map['special_allowance'] as num?)?.toDouble() ?? 0.0,
      travelAllowance: (map['travel_allowance'] as num?)?.toDouble() ?? 0.0,
      otherAllowance: (map['other_allowance'] as num?)?.toDouble() ?? 0.0,
      incentive: (map['incentive'] as num?)?.toDouble() ?? 0.0,
      carryForward: map['carry_forward'] as String? ?? '-',
      othersEarning: (map['others_earning'] as num?)?.toDouble() ?? 0.0,
      cumulativeIncentive: (map['cumulative_incentive'] as num?)?.toDouble() ?? 0.0,
      bonus: (map['bonus'] as num?)?.toDouble() ?? 0.0,
      ot: (map['ot'] as num?)?.toDouble() ?? 0.0,
      pf: (map['pf'] as num?)?.toDouble() ?? 0.0,
      tax: (map['tax'] as num?)?.toDouble() ?? 0.0,
      esi: (map['esi'] as num?)?.toDouble() ?? 0.0,
      lop: (map['lop'] as num?)?.toDouble() ?? 0.0,
      companyLoan: (map['company_loan'] as num?)?.toDouble() ?? 0.0,
      salaryAdvance: (map['salary_advance'] as num?)?.toDouble() ?? 0.0,
      othersDeduction: (map['others_deduction'] as num?)?.toDouble() ?? 0.0,
      staffWelfareContribution: (map['staff_welfare_contribution'] as num?)?.toDouble() ?? 0.0,
      greeting: (map['greeting'] as num?)?.toDouble() ?? 0.0,
      netSalary: (map['net_salary'] as num?)?.toDouble() ?? 0.0,
      status: map['status'] as String? ?? 'Pending',
      paymentDate: map['payment_date'] as String? ?? '',
      paymentMethod: map['payment_method'] as String? ?? 'Bank Transfer',
      periodStartDate: map['period_start_date'] as String? ?? '',
      periodEndDate: map['period_end_date'] as String? ?? '',
      processingDate: map['processing_date'] as String? ?? '',
      loanDescription: map['loan_description'] as String? ?? '',
      advanceDescription: map['advance_description'] as String? ?? '',
      isDisputed: map['is_disputed'] == 1 || map['is_disputed'] == true,
      disputeComment: map['dispute_comment'] as String? ?? '',
    );
  }

  PayrollRecord copyWith({
    int? id,
    int? employeeId,
    String? employeeUuid,
    String? employeeCode,
    String? employeeName,
    String? month,
    int? presentDays,
    int? lateDays,
    int? absentDays,
    int? leaveDays,
    int? onDutyCount,
    int? weeklyOffCount,
    int? holidayCount,
    int? missingCheckoutCount,
    int? insufficientHoursCount,
    int? totalWorkingDays,
    double? totalRequiredHours,
    double? totalWorkingHours,
    double? totalShortfallHours,
    double? totalOvertimeHours,
    String? designation,
    String? department,
    String? emailId,
    String? panNumber,
    String? pfNumber,
    String? esiNumber,
    String? bankName,
    String? bankAcctNo,
    String? branch,
    String? ifscCode,
    double? basicPay,
    double? hra,
    double? educationAllowance,
    double? specialAllowance,
    double? travelAllowance,
    double? otherAllowance,
    double? incentive,
    String? carryForward,
    double? othersEarning,
    double? cumulativeIncentive,
    double? bonus,
    double? ot,
    double? pf,
    double? tax,
    double? esi,
    double? lop,
    double? companyLoan,
    double? salaryAdvance,
    double? othersDeduction,
    double? staffWelfareContribution,
    double? greeting,
    double? netSalary,
    String? status,
    String? paymentDate,
    String? paymentMethod,
    String? periodStartDate,
    String? periodEndDate,
    String? processingDate,
    String? loanDescription,
    String? advanceDescription,
    bool? isDisputed,
    String? disputeComment,
  }) {
    return PayrollRecord(
      id: id ?? this.id,
      employeeId: employeeId ?? this.employeeId,
      employeeUuid: employeeUuid ?? this.employeeUuid,
      employeeCode: employeeCode ?? this.employeeCode,
      employeeName: employeeName ?? this.employeeName,
      month: month ?? this.month,
      presentDays: presentDays ?? this.presentDays,
      lateDays: lateDays ?? this.lateDays,
      absentDays: absentDays ?? this.absentDays,
      leaveDays: leaveDays ?? this.leaveDays,
      onDutyCount: onDutyCount ?? this.onDutyCount,
      weeklyOffCount: weeklyOffCount ?? this.weeklyOffCount,
      holidayCount: holidayCount ?? this.holidayCount,
      missingCheckoutCount: missingCheckoutCount ?? this.missingCheckoutCount,
      insufficientHoursCount: insufficientHoursCount ?? this.insufficientHoursCount,
      totalWorkingDays: totalWorkingDays ?? this.totalWorkingDays,
      totalRequiredHours: totalRequiredHours ?? this.totalRequiredHours,
      totalWorkingHours: totalWorkingHours ?? this.totalWorkingHours,
      totalShortfallHours: totalShortfallHours ?? this.totalShortfallHours,
      totalOvertimeHours: totalOvertimeHours ?? this.totalOvertimeHours,
      designation: designation ?? this.designation,
      department: department ?? this.department,
      emailId: emailId ?? this.emailId,
      panNumber: panNumber ?? this.panNumber,
      pfNumber: pfNumber ?? this.pfNumber,
      esiNumber: esiNumber ?? this.esiNumber,
      bankName: bankName ?? this.bankName,
      bankAcctNo: bankAcctNo ?? this.bankAcctNo,
      branch: branch ?? this.branch,
      ifscCode: ifscCode ?? this.ifscCode,
      basicPay: basicPay ?? this.basicPay,
      hra: hra ?? this.hra,
      educationAllowance: educationAllowance ?? this.educationAllowance,
      specialAllowance: specialAllowance ?? this.specialAllowance,
      travelAllowance: travelAllowance ?? this.travelAllowance,
      otherAllowance: otherAllowance ?? this.otherAllowance,
      incentive: incentive ?? this.incentive,
      carryForward: carryForward ?? this.carryForward,
      othersEarning: othersEarning ?? this.othersEarning,
      cumulativeIncentive: cumulativeIncentive ?? this.cumulativeIncentive,
      bonus: bonus ?? this.bonus,
      ot: ot ?? this.ot,
      pf: pf ?? this.pf,
      tax: tax ?? this.tax,
      esi: esi ?? this.esi,
      lop: lop ?? this.lop,
      companyLoan: companyLoan ?? this.companyLoan,
      salaryAdvance: salaryAdvance ?? this.salaryAdvance,
      othersDeduction: othersDeduction ?? this.othersDeduction,
      staffWelfareContribution: staffWelfareContribution ?? this.staffWelfareContribution,
      greeting: greeting ?? this.greeting,
      netSalary: netSalary ?? this.netSalary,
      status: status ?? this.status,
      paymentDate: paymentDate ?? this.paymentDate,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      periodStartDate: periodStartDate ?? this.periodStartDate,
      periodEndDate: periodEndDate ?? this.periodEndDate,
      processingDate: processingDate ?? this.processingDate,
      loanDescription: loanDescription ?? this.loanDescription,
      advanceDescription: advanceDescription ?? this.advanceDescription,
      isDisputed: isDisputed ?? this.isDisputed,
      disputeComment: disputeComment ?? this.disputeComment,
    );
  }
}

class PayrollPeriod {
  final DateTime startDate;
  final DateTime endDateExclusive;
  final DateTime processingDate;
  final DateTime paymentDate;

  const PayrollPeriod({
    required this.startDate,
    required this.endDateExclusive,
    required this.processingDate,
    required this.paymentDate,
  });

  String get displayPeriodString {
    final startStr = _formatMonthDayYear(startDate);
    final endDisplay = endDateExclusive.subtract(const Duration(seconds: 1));
    final endStr = _formatMonthDayYear(endDisplay);
    return '$startStr – $endStr';
  }

  String get startDateFormatted => _formatDash(startDate);
  String get endDateFormatted => _formatDash(endDateExclusive.subtract(const Duration(seconds: 1)));
  String get processingDateFormatted => _formatDash(processingDate);
  String get paymentDateFormatted => _formatDash(paymentDate);

  static String _formatMonthDayYear(DateTime dt) {
    final months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final day = dt.day.toString().padLeft(2, '0');
    return '$day ${months[dt.month - 1]} ${dt.year}';
  }

  static String _formatDash(DateTime dt) {
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    return '$day-$month-${dt.year}';
  }
}

class PayrollSettings {
  final int id;
  final double penaltyPerLateDay;
  final int allowedLateDays;
  final double workingDaysInMonth;
  final double standardDailyWorkingHours;
  final int lateGraceMinutes;
  final int allowedLateOccurrences;
  final int payrollStartDay;
  final int payrollEndDay;
  final int processingDay;
  final int paymentDay;

  int get payrollCutoffDay => payrollStartDay;

  const PayrollSettings({
    this.id = 1,
    this.penaltyPerLateDay = 0.0,
    this.allowedLateDays = 3,
    this.workingDaysInMonth = 26.0,
    this.standardDailyWorkingHours = 9.0,
    this.lateGraceMinutes = 10,
    this.allowedLateOccurrences = 3,
    this.payrollStartDay = 20,
    this.payrollEndDay = 20,
    this.processingDay = 21,
    this.paymentDay = 21,
  });

  PayrollPeriod getPayrollPeriod(int year, int month) {
    // Determine whether this payroll cycle crosses month boundaries
    final bool isCrossMonth = payrollStartDay > payrollEndDay || (payrollStartDay == payrollEndDay && payrollStartDay > 1);

    final DateTime start;
    if (isCrossMonth) {
      final prevMonthDate = DateTime(year, month - 1, 1);
      start = DateTime(prevMonthDate.year, prevMonthDate.month, payrollStartDay);
    } else {
      start = DateTime(year, month, payrollStartDay);
    }

    final DateTime endExclusive = DateTime(year, month, payrollEndDay).add(const Duration(days: 1));

    final processing = DateTime(year, month, processingDay);
    final payment = DateTime(year, month, paymentDay);

    return PayrollPeriod(
      startDate: start,
      endDateExclusive: endExclusive,
      processingDate: processing,
      paymentDate: payment,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'penalty_per_late_day': penaltyPerLateDay,
      'allowed_late_days': allowedLateDays,
      'working_days_in_month': workingDaysInMonth,
      'standard_daily_working_hours': standardDailyWorkingHours,
      'late_grace_minutes': lateGraceMinutes,
      'allowed_late_occurrences': allowedLateOccurrences,
      'payroll_start_day': payrollStartDay,
      'payroll_end_day': payrollEndDay,
      'processing_day': processingDay,
      'payment_day': paymentDay,
      'payroll_cutoff_day': payrollStartDay,
    };
  }

  factory PayrollSettings.fromMap(Map<String, dynamic> map) {
    final startDay = map['payroll_start_day'] as int? ?? map['payroll_cutoff_day'] as int? ?? 20;
    final occurrences = map['allowed_late_occurrences'] as int? ?? map['allowed_late_days'] as int? ?? 3;
    return PayrollSettings(
      id: map['id'] as int? ?? 1,
      penaltyPerLateDay: (map['penalty_per_late_day'] as num?)?.toDouble() ?? 0.0,
      allowedLateDays: occurrences,
      workingDaysInMonth: (map['working_days_in_month'] as num?)?.toDouble() ?? 26.0,
      standardDailyWorkingHours: (map['standard_daily_working_hours'] as num?)?.toDouble() ?? 9.0,
      lateGraceMinutes: map['late_grace_minutes'] as int? ?? 10,
      allowedLateOccurrences: occurrences,
      payrollStartDay: startDay,
      payrollEndDay: map['payroll_end_day'] as int? ?? 20,
      processingDay: map['processing_day'] as int? ?? 21,
      paymentDay: map['payment_day'] as int? ?? 21,
    );
  }

  PayrollSettings copyWith({
    int? id,
    double? penaltyPerLateDay,
    int? allowedLateDays,
    double? workingDaysInMonth,
    double? standardDailyWorkingHours,
    int? lateGraceMinutes,
    int? allowedLateOccurrences,
    int? payrollStartDay,
    int? payrollEndDay,
    int? processingDay,
    int? paymentDay,
  }) {
    return PayrollSettings(
      id: id ?? this.id,
      penaltyPerLateDay: penaltyPerLateDay ?? this.penaltyPerLateDay,
      allowedLateDays: allowedLateDays ?? this.allowedLateDays,
      workingDaysInMonth: workingDaysInMonth ?? this.workingDaysInMonth,
      standardDailyWorkingHours: standardDailyWorkingHours ?? this.standardDailyWorkingHours,
      lateGraceMinutes: lateGraceMinutes ?? this.lateGraceMinutes,
      allowedLateOccurrences: allowedLateOccurrences ?? this.allowedLateOccurrences,
      payrollStartDay: payrollStartDay ?? this.payrollStartDay,
      payrollEndDay: payrollEndDay ?? this.payrollEndDay,
      processingDay: processingDay ?? this.processingDay,
      paymentDay: paymentDay ?? this.paymentDay,
    );
  }
}

