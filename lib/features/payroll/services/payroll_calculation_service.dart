import '../../attendance/domain/attendance_record.dart';
import '../../attendance/domain/monthly_attendance_result.dart';
import '../../employee/domain/employee.dart';
import '../../incentive/domain/incentive_payout_ledger.dart';
import '../../incentive/domain/incentive_request.dart';
import '../../incentive/domain/incentive_settings.dart';
import '../../leave/domain/leave_request.dart';
import '../../loan/domain/employee_loan.dart';
import '../../on_duty/domain/on_duty_assignment.dart';
import '../../permission/domain/permission_request.dart';
import '../domain/payroll.dart';
import '../domain/payroll_input_override.dart';

class IncentiveCalculationResult {
  final double totalEarnedIncentive;
  final double immediateIncentive;
  final double currentDeferredIncentive;
  final double releasedDeferredIncentive;
  final double totalPayableIncentive;
  final double cumulativeTotal;
  final double totalPendingDeferredBalance;
  final List<IncentivePayoutLedger> eligibleLedgersToRelease;
  final bool isReleaseCycle;

  const IncentiveCalculationResult({
    required this.totalEarnedIncentive,
    required this.immediateIncentive,
    required this.currentDeferredIncentive,
    required this.releasedDeferredIncentive,
    required this.totalPayableIncentive,
    required this.cumulativeTotal,
    required this.totalPendingDeferredBalance,
    required this.eligibleLedgersToRelease,
    required this.isReleaseCycle,
  });

  // Backward compatibility aliases
  double get cycleIncentive => totalPayableIncentive;
}

class PayrollCalculationService {
  static DateTime? _parseDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    try {
      if ((value as dynamic).toDate != null) {
        return (value as dynamic).toDate() as DateTime;
      }
    } catch (_) {}
    final str = value.toString().trim();
    if (str.isEmpty) return null;
    final iso = DateTime.tryParse(str);
    if (iso != null) return iso;
    final dmyMatch = RegExp(r'^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})').firstMatch(str);
    if (dmyMatch != null) {
      final day = int.tryParse(dmyMatch.group(1)!);
      final month = int.tryParse(dmyMatch.group(2)!);
      final year = int.tryParse(dmyMatch.group(3)!);
      if (day != null && month != null && year != null) {
        return DateTime(year, month, day);
      }
    }
    return null;
  }

  static ({int year, int monthNum}) parseMonthYear(String month) {
    final now = DateTime.now();
    int year = now.year;
    int monthNum = now.month;

    final parts = month.trim().split(' ');
    if (parts.length >= 2) {
      final yearParsed = int.tryParse(parts[1]);
      if (yearParsed != null) year = yearParsed;
      final monthMap = {
        'january': 1, 'jan': 1, 'february': 2, 'feb': 2, 'march': 3, 'mar': 3,
        'april': 4, 'apr': 4, 'may': 5, 'june': 6, 'jun': 6, 'july': 7, 'jul': 7,
        'august': 8, 'aug': 8, 'september': 9, 'sep': 9, 'october': 10, 'oct': 10,
        'november': 11, 'nov': 11, 'december': 12, 'dec': 12
      };
      final m = monthMap[parts[0].toLowerCase()];
      if (m != null) monthNum = m;
    }
    return (year: year, monthNum: monthNum);
  }

  /// Single source of truth for 3-Table Incentive calculation
  static IncentiveCalculationResult calculateIncentives({
    required Employee employee,
    required List<IncentiveRequest> requests,
    required PayrollPeriod period,
    String? cycleMonth,
    IncentiveSettings incentiveSettings = const IncentiveSettings(),
    List<IncentivePayoutLedger>? ledgers,
    double? overrideEarnedIncentive,
  }) {
    final empUuid = employee.employeeUuid.trim();
    final normEmpName = employee.fullName.trim().toLowerCase();
    final normEmpCode = employee.employeeId.trim().toLowerCase().replaceAll('-', '').replaceAll(' ', '');
    final empPrefix = employee.employeeId.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');

    final approved = requests.where((req) {
      if (req.status.trim().toLowerCase() != 'approved') return false;

      final reqUuid = req.employeeUuid.trim();
      if (empUuid.isNotEmpty && reqUuid.isNotEmpty) {
        return reqUuid == empUuid;
      }

      final reqCodeClean = req.employeeCode.trim().toLowerCase().replaceAll('-', '').replaceAll(' ', '');
      final reqPrefix = req.employeeCode.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
      if (normEmpCode.isNotEmpty && reqCodeClean.isNotEmpty) {
        if (reqCodeClean == normEmpCode) return true;
        if (empPrefix.isNotEmpty && reqPrefix.isNotEmpty && empPrefix != reqPrefix) {
          return false;
        }
        final empDigits = normEmpCode.replaceAll(RegExp(r'\D'), '');
        final reqDigits = reqCodeClean.replaceAll(RegExp(r'\D'), '');
        return empDigits.isNotEmpty && empDigits == reqDigits;
      }

      if (req.employeeId != null && req.employeeId == employee.id) return true;

      final reqName = req.employeeName.trim().toLowerCase();
      final reqNameAsCode = reqName.replaceAll('-', '').replaceAll(' ', '');
      if (normEmpName.isNotEmpty && reqName == normEmpName) return true;
      if (normEmpCode.isNotEmpty && reqNameAsCode == normEmpCode) return true;

      return false;
    }).toList();

    double totalEarnedInCycle = 0.0;
    double cumulativeTotal = 0.0;

    final startOnly = DateTime(period.startDate.year, period.startDate.month, period.startDate.day);
    final endOnly = DateTime(period.endDateExclusive.year, period.endDateExclusive.month, period.endDateExclusive.day);

    for (final req in approved) {
      final amt = req.approvedAmount ?? req.amount;
      final dt = _parseDateTime(req.createdAt);
      if (dt == null) {
        totalEarnedInCycle += amt;
        cumulativeTotal += amt;
        continue;
      }
      final localDt = dt.toLocal();
      final dateOnly = DateTime(localDt.year, localDt.month, localDt.day);

      // Check if inside cycle
      final inCycle = !dateOnly.isBefore(startOnly) && dateOnly.isBefore(endOnly);
      if (inCycle) {
        totalEarnedInCycle += amt;
      }

      // Check if up to end of cycle for cumulative
      if (dateOnly.isBefore(endOnly)) {
        cumulativeTotal += amt;
      }
    }

    // Apply manual or CSV/Excel override to total earned incentive if provided
    if (overrideEarnedIncentive != null) {
      cumulativeTotal = (cumulativeTotal - totalEarnedInCycle + overrideEarnedIncentive).clamp(0.0, double.infinity);
      totalEarnedInCycle = overrideEarnedIncentive;
    }

    // 1. Table 1 & Table 2 Split (50% Immediate / 50% Deferred)
    final double immediatePercentage = incentiveSettings.immediatePercentage / 100.0;
    final double deferredPercentage = incentiveSettings.deferredPercentage / 100.0;

    final double immediateIncentive = incentiveSettings.is3TableRuleEnabled
        ? (totalEarnedInCycle * immediatePercentage)
        : totalEarnedInCycle;

    final double currentDeferredIncentive = incentiveSettings.is3TableRuleEnabled
        ? (totalEarnedInCycle * deferredPercentage)
        : 0.0;

    // 2. Table 3: Check if this is a configured release cycle
    final currentCycleName = cycleMonth ?? '';
    final parsed = parseMonthYear(currentCycleName);
    final bool isReleaseCycle = incentiveSettings.isReleaseCycle(currentCycleName, monthNum: parsed.monthNum);

    double releasedDeferredIncentive = 0.0;
    final List<IncentivePayoutLedger> eligibleLedgers = [];

    // Filter ledgers for this employee (prefer employee_uuid, guard cross-UUID collisions)
    final empLedgers = (ledgers ?? []).where((l) {
      if (empUuid.isNotEmpty && l.employeeUuid.isNotEmpty) {
        return l.employeeUuid == empUuid;
      }
      return l.employeeId == employee.id;
    }).toList();

    double pastPendingBalance = 0.0;
    for (final l in empLedgers) {
      final isFromPastCycle = l.earnedCycle.trim().toLowerCase() != currentCycleName.trim().toLowerCase();

      // Check if eligible to be released in this cycle:
      // (a) It was from a previous cycle and is currently Pending
      // (b) OR it was already marked Released for *this specific* cycle (idempotency during payroll re-calculation)
      final isReleasedForThisCycle = l.isReleased && l.releaseCycle?.trim().toLowerCase() == currentCycleName.trim().toLowerCase();

      if (isFromPastCycle && (l.isPending || isReleasedForThisCycle)) {
        if (isReleaseCycle) {
          releasedDeferredIncentive += l.deferredAmount;
          eligibleLedgers.add(l);
        } else if (l.isPending) {
          pastPendingBalance += l.deferredAmount;
        }
      } else if (isFromPastCycle && l.isPending) {
        pastPendingBalance += l.deferredAmount;
      }
    }

    final double totalPayableIncentive = immediateIncentive + releasedDeferredIncentive;
    final double totalPendingDeferredBalance = pastPendingBalance + currentDeferredIncentive;

    return IncentiveCalculationResult(
      totalEarnedIncentive: totalEarnedInCycle,
      immediateIncentive: immediateIncentive,
      currentDeferredIncentive: currentDeferredIncentive,
      releasedDeferredIncentive: releasedDeferredIncentive,
      totalPayableIncentive: totalPayableIncentive,
      cumulativeTotal: cumulativeTotal,
      totalPendingDeferredBalance: totalPendingDeferredBalance,
      eligibleLedgersToRelease: eligibleLedgers,
      isReleaseCycle: isReleaseCycle,
    );
  }


  static ({double emiAmount, String loanDescription}) calculateLoanEmi({
    required EmployeeLoan? loan,
    required String month,
    required PayrollSettings settings,
    double? customOverrideAmount,
  }) {
    if (loan == null || loan.actualRemainingBalance <= 0 || loan.status == 'Closed') {
      return (emiAmount: 0.0, loanDescription: '');
    }

    final pStart = settings.payrollStartDay;
    final pEnd = settings.payrollEndDay;

    // 1. Direct admin override (from custom input or file upload override)
    if (customOverrideAmount != null) {
      final finalEmi = customOverrideAmount.clamp(0.0, loan.actualRemainingBalance);
      final unpaidDeficit = (loan.emiAmount - finalEmi);
      final String desc;
      if (unpaidDeficit > 0.01) {
        desc = loan.loanId.isNotEmpty
            ? 'Partial EMI (₹${finalEmi.toStringAsFixed(0)} of ₹${loan.emiAmount.toStringAsFixed(0)}) - ₹${unpaidDeficit.toStringAsFixed(0)} carried forward (${loan.loanId})'
            : 'Partial EMI (₹${finalEmi.toStringAsFixed(0)} of ₹${loan.emiAmount.toStringAsFixed(0)}) - Carried forward';
      } else {
        desc = loan.loanId.isNotEmpty ? 'Loan EMI (${loan.loanId})' : 'Loan EMI';
      }
      return (emiAmount: double.parse(finalEmi.toStringAsFixed(2)), loanDescription: desc);
    }

    // 2. Check if original tenure has finished and awaits admin extension decision
    final (reqYear, reqMonthNum) = EmployeeLoan.parseMonthYear(month);
    final (origLastYear, origLastMonthNum) = EmployeeLoan.parseMonthYear(loan.originalLastDeductionMonth);
    final isBeyondOriginalTenure = reqYear > origLastYear || (reqYear == origLastYear && reqMonthNum > origLastMonthNum);
    final isNotInSchedule = loan.scheduleMonths.isNotEmpty &&
        !loan.scheduleMonths.any((m) => m.trim().toLowerCase() == month.trim().toLowerCase());

    if ((isBeyondOriginalTenure || (isNotInSchedule && loan.isOriginalTenureFinished)) && loan.extensionInstallments <= 0) {
      // Payroll must not deduct loan EMI beyond original tenure until an extension is approved by Admin
      final desc = loan.loanId.isNotEmpty
          ? 'Tenure Completed (Pending Balance ₹${loan.actualRemainingBalance.toStringAsFixed(0)} - Awaiting Extension Decision) - ${loan.loanId}'
          : 'Tenure Completed (Pending Balance ₹${loan.actualRemainingBalance.toStringAsFixed(0)} - Awaiting Extension Decision)';
      return (emiAmount: 0.0, loanDescription: desc);
    }

    // 3. Case A: Current month has an approved full EMI pause request (0 deduction)
    if (loan.isMonthPaused(month)) {
      final String pauseNote = loan.loanId.isNotEmpty
          ? 'EMI Deferred for $month (${loan.loanId}) - Carried forward'
          : 'EMI Deferred for $month - Carried forward';
      return (emiAmount: 0.0, loanDescription: pauseNote);
    }

    // Determine baseline scheduled target EMI for this month before considering direct payments
    final double scheduledTargetEmi;
    final String baseDescription;

    // 4. Case B: Current month has an approved Flexible EMI request (partial deduction)
    final flexibleReq = loan.getApprovedFlexibleRequestForMonth(month);
    if (flexibleReq != null) {
      final approvedAmt = flexibleReq.approvedAmount ?? flexibleReq.requestedAmount ?? (loan.emiAmount / 2);
      final finalEmi = approvedAmt.clamp(0.0, loan.actualRemainingBalance);
      final unpaid = (loan.emiAmount - finalEmi).clamp(0.0, double.infinity);
      final String flexNote = loan.loanId.isNotEmpty
          ? 'Partial EMI (₹${finalEmi.toStringAsFixed(0)} of ₹${loan.emiAmount.toStringAsFixed(0)}) - ₹${unpaid.toStringAsFixed(0)} carried forward (${loan.loanId})'
          : 'Partial EMI (₹${finalEmi.toStringAsFixed(0)} of ₹${loan.emiAmount.toStringAsFixed(0)}) - Carried forward';
      scheduledTargetEmi = finalEmi;
      baseDescription = flexNote;
    } else {
      // 5. Case C: Recovering an unrecovered deferred pause from an earlier month (2x EMI)
      final unrecoveredDeferred = loan.getUnrecoveredDeferredRequestBefore(month);
      if (unrecoveredDeferred != null) {
        final defMonthIdx = loan.scheduleMonths.indexWhere((m) => m.trim().toLowerCase() == unrecoveredDeferred.month.trim().toLowerCase());
        final defMonthEmi = defMonthIdx != -1
            ? loan.emiForInstallment(defMonthIdx, payrollStartDay: pStart, payrollEndDay: pEnd)
            : (loan.interestRate > 0 ? loan.emiForInstallment(loan.paidInstallments, payrollStartDay: pStart, payrollEndDay: pEnd) : loan.emiAmount);

        final monthIdx = loan.scheduleMonths.indexWhere((m) => m.trim().toLowerCase() == month.trim().toLowerCase());
        final currentMonthEmi = monthIdx != -1
            ? loan.emiForInstallment(monthIdx, payrollStartDay: pStart, payrollEndDay: pEnd)
            : (loan.interestRate > 0 ? loan.emiForInstallment(loan.paidInstallments, payrollStartDay: pStart, payrollEndDay: pEnd) : loan.emiAmount);

        final total2xAmount = currentMonthEmi + defMonthEmi;
        final maxRecoverable = loan.actualRemainingBalance;
        final finalEmi = (total2xAmount > maxRecoverable && maxRecoverable > 0) ? maxRecoverable : total2xAmount;

        final note = loan.loanId.isNotEmpty
            ? 'Loan EMI (${loan.loanId} - 2 EMIs: deferred ${unrecoveredDeferred.month} + $month)'
            : 'Loan EMI (2 EMIs: deferred ${unrecoveredDeferred.month} + $month)';

        scheduledTargetEmi = finalEmi;
        baseDescription = note;
      } else {
        // 6. Case D: Normal installment or admin-approved extended tenure installment
        final monthIdx = loan.scheduleMonths.indexWhere((m) => m.trim().toLowerCase() == month.trim().toLowerCase());
        double currentMonthEmi = monthIdx != -1
            ? loan.emiForInstallment(monthIdx, payrollStartDay: pStart, payrollEndDay: pEnd)
            : (loan.interestRate > 0 ? loan.emiForInstallment(loan.paidInstallments, payrollStartDay: pStart, payrollEndDay: pEnd) : loan.emiAmount);

        final maxRecoverable = loan.actualRemainingBalance;
        // On final installment, clear the remaining balance cleanly if within rounding tolerance
        if (monthIdx != -1 && monthIdx == loan.totalTenureMonths - 1 && maxRecoverable > 0 && maxRecoverable <= currentMonthEmi * 1.5) {
          currentMonthEmi = maxRecoverable;
        }
        final finalEmi = (currentMonthEmi > maxRecoverable && maxRecoverable > 0) ? maxRecoverable : currentMonthEmi;

        final bool isExtended = monthIdx != -1 && (monthIdx >= loan.baseInstallments);
        final String installmentNote;
        if (isExtended) {
          final extNum = monthIdx - loan.baseInstallments + 1;
          installmentNote = loan.loanId.isNotEmpty
              ? 'Admin Extended Installment $extNum of ${loan.extensionInstallments} (${loan.loanId})'
              : 'Admin Extended Installment $extNum of ${loan.extensionInstallments}';
        } else if (finalEmi < currentMonthEmi && finalEmi == maxRecoverable) {
          installmentNote = loan.loanId.isNotEmpty
              ? 'Final Installment (Balance ₹${finalEmi.toStringAsFixed(0)}) - ${loan.loanId}'
              : 'Final Installment (Balance ₹${finalEmi.toStringAsFixed(0)})';
        } else {
          installmentNote = monthIdx != -1
              ? 'Installment ${monthIdx + 1} of ${loan.totalTenureMonths} (${loan.loanId})'
              : (loan.loanId.isNotEmpty ? 'Loan EMI (${loan.loanId})' : 'Loan EMI');
        }

        scheduledTargetEmi = finalEmi;
        baseDescription = installmentNote;
      }
    }

    // 6. Direct Payment to Admin / Prepayment check:
    // If the employee already paid directly to the admin for this month, adjust or zero out salary deduction
    final alreadyPaidForMonth = loan.repayments
        .where((r) => r.month.trim().toLowerCase() == month.trim().toLowerCase())
        .fold<double>(0.0, (sum, r) => sum + r.amount);

    final hasDirectPayment = loan.repayments.any(
        (r) => r.month.trim().toLowerCase() == month.trim().toLowerCase() && r.isDirectPayment);

    if (alreadyPaidForMonth > 0) {
      if (alreadyPaidForMonth >= scheduledTargetEmi) {
        // Fully covered or overpaid directly to admin
        final extraAdvance = alreadyPaidForMonth - scheduledTargetEmi;
        final String note;
        if (hasDirectPayment) {
          if (extraAdvance > 0.01) {
            note = loan.loanId.isNotEmpty
                ? 'Paid Directly to Admin: ₹${alreadyPaidForMonth.toStringAsFixed(0)} received (Covered full EMI + ₹${extraAdvance.toStringAsFixed(0)} advance) - ${loan.loanId}'
                : 'Paid Directly to Admin: ₹${alreadyPaidForMonth.toStringAsFixed(0)} received (Covered full EMI + ₹${extraAdvance.toStringAsFixed(0)} advance)';
          } else {
            note = loan.loanId.isNotEmpty
                ? 'Paid Directly to Admin: ₹${alreadyPaidForMonth.toStringAsFixed(0)} received (${loan.loanId})'
                : 'Paid Directly to Admin: ₹${alreadyPaidForMonth.toStringAsFixed(0)} received';
          }
        } else {
          note = loan.loanId.isNotEmpty
              ? 'Already Paid: ₹${alreadyPaidForMonth.toStringAsFixed(0)} (${loan.loanId})'
              : 'Already Paid: ₹${alreadyPaidForMonth.toStringAsFixed(0)}';
        }
        return (emiAmount: 0.0, loanDescription: note);
      } else {
        // Partially covered directly, deduct only the remaining difference from salary
        final remainingDeduction = (scheduledTargetEmi - alreadyPaidForMonth).clamp(0.0, loan.actualRemainingBalance);
        final String note;
        if (hasDirectPayment) {
          note = loan.loanId.isNotEmpty
              ? 'Partial Direct Payment: ₹${alreadyPaidForMonth.toStringAsFixed(0)} paid to admin, ₹${remainingDeduction.toStringAsFixed(0)} from salary (${loan.loanId})'
              : 'Partial Direct Payment: ₹${alreadyPaidForMonth.toStringAsFixed(0)} paid to admin, ₹${remainingDeduction.toStringAsFixed(0)} from salary';
        } else {
          note = loan.loanId.isNotEmpty
              ? 'Partial Payment: ₹${alreadyPaidForMonth.toStringAsFixed(0)} already paid, ₹${remainingDeduction.toStringAsFixed(0)} from salary (${loan.loanId})'
              : 'Partial Payment: ₹${alreadyPaidForMonth.toStringAsFixed(0)} already paid, ₹${remainingDeduction.toStringAsFixed(0)} from salary';
        }
        return (emiAmount: double.parse(remainingDeduction.toStringAsFixed(2)), loanDescription: note);
      }
    }

    return (emiAmount: double.parse(scheduledTargetEmi.toStringAsFixed(2)), loanDescription: baseDescription);
  }

  /// Single Source of Truth for Employee Payroll Calculation
  static PayrollRecord calculatePayrollRecord({
    required Employee employee,
    required String month,
    required PayrollSettings settings,
    required List<AttendanceRecord> attendanceRecords,
    List<LeaveRequest>? leaves,
    List<OnDutyAssignment>? onDutyAssignments,
    List<String>? holidays,
    List<PermissionRequest>? permissions,
    List<IncentiveRequest>? incentives,
    IncentiveSettings incentiveSettings = const IncentiveSettings(),
    List<IncentivePayoutLedger>? ledgers,
    EmployeeLoan? activeLoan,
    PayrollInputOverride? overrideInput,
    double manualOthersEarning = 0.0,
    double manualBonus = 0.0,
    double manualOt = 0.0,
    String carryForward = '-',
    double manualSalaryAdvance = 0.0,
    String advanceDescription = '',
    double manualOthersDeduction = 0.0,
    double manualStaffWelfare = 0.0,
    String status = 'Processed',
  }) {
    final parsed = parseMonthYear(month);
    final period = settings.getPayrollPeriod(parsed.year, parsed.monthNum);

    // 1. Monthly Attendance Calculation
    final attendanceResult = MonthlyAttendanceCalculator.calculate(
      employee: employee,
      year: parsed.year,
      month: parsed.monthNum,
      records: attendanceRecords,
      leaves: leaves,
      onDutyAssignments: onDutyAssignments,
      holidays: holidays,
      permissions: permissions,
      startDate: period.startDate,
      endDateExclusive: period.endDateExclusive,
    );

    // 2. Standard CTC & Allowances (supports non-persistent upload overrides)
    final basic = overrideInput?.basic ?? (employee.salaryBasic as num?)?.toDouble() ?? 0.0;
    final hra = overrideInput?.hra ?? (employee.salaryHra as num?)?.toDouble() ?? 0.0;
    final edu = overrideInput?.educationAllowance ?? (employee.salaryEducationAllowance as num?)?.toDouble() ?? 0.0;
    final special = overrideInput?.specialAllowance ?? (employee.salarySpecialAllowance as num?)?.toDouble() ?? 0.0;
    final travel = overrideInput?.travelAllowance ?? (employee.salaryTravelAllowance as num?)?.toDouble() ?? 0.0;
    final otherAllow = overrideInput?.otherAllowance ?? (employee.salaryOtherAllowance as num?)?.toDouble() ?? 0.0;
    final standardGross = employee.salaryTotalCtc > 0
        ? employee.salaryTotalCtc
        : (basic + hra + edu + special + travel + otherAllow);

    // 3. Loss of Pay (LOP) & Date of Joining (DOJ) Pro-rata
    final beforeJoiningDays = attendanceResult.beforeJoiningCount;
    final totalDaysInCycle = attendanceResult.totalDaysInMonth;
    final eligibleDays = (totalDaysInCycle - beforeJoiningDays).clamp(0, totalDaysInCycle);

    final scheduledWorkingDays = settings.workingDaysInMonth > 0
        ? settings.workingDaysInMonth
        : (attendanceResult.totalWorkingDays > 0 ? attendanceResult.totalWorkingDays.toDouble() : 26.0);
    final dailyRequiredHours = settings.standardDailyWorkingHours > 0
        ? settings.standardDailyWorkingHours
        : (employee.requiredWorkingHours > 0 ? employee.requiredWorkingHours : 9.0);

    final scheduledHours = scheduledWorkingDays * dailyRequiredHours;
    final hourlyRate = scheduledHours > 0 ? (standardGross / scheduledHours) : 0.0;

    final perDaySalary = scheduledWorkingDays > 0 ? (standardGross / scheduledWorkingDays) : 0.0;
    final baseEligibleGross = beforeJoiningDays > 0
        ? (perDaySalary * eligibleDays).clamp(0.0, standardGross)
        : standardGross;

    final rawShortfall = attendanceResult.totalShortfallHours;
    final paidLeaveHours = attendanceResult.onLeaveCount * dailyRequiredHours;
    final lopHours = (rawShortfall - paidLeaveHours).clamp(0.0, 9999.0);
    final calculatedLopAmount = double.parse((lopHours * hourlyRate).toStringAsFixed(2));
    final earnedGross = (baseEligibleGross - calculatedLopAmount).clamp(0.0, standardGross);

    final earningRatio = (beforeJoiningDays > 0 && standardGross > 0)
        ? (earnedGross / standardGross)
        : 1.0;

    final effectiveBasic = beforeJoiningDays > 0 ? (basic * earningRatio) : basic;
    final effectiveHra = beforeJoiningDays > 0 ? (hra * earningRatio) : hra;
    final effectiveEdu = beforeJoiningDays > 0 ? (edu * earningRatio) : edu;
    final effectiveSpecial = beforeJoiningDays > 0 ? (special * earningRatio) : special;
    final effectiveTravel = beforeJoiningDays > 0 ? (travel * earningRatio) : travel;
    final effectiveOther = beforeJoiningDays > 0 ? (otherAllow * earningRatio) : otherAllow;

    final standardPf = overrideInput?.pf ?? (employee.salaryPf as num?)?.toDouble() ?? 0.0;
    final effectivePf = beforeJoiningDays > 0 ? (earnedGross > 0 ? (standardPf * earningRatio) : 0.0) : standardPf;
    final tax = overrideInput?.tax ?? (employee.salaryTax as num?)?.toDouble() ?? 0.0;
    final esi = overrideInput?.esi ?? (employee.salaryEsi as num?)?.toDouble() ?? 0.0;

    // 4. Incentives (3-Table calculation: 50% Immediate + 50% Deferred + Release)
    final incentiveMetrics = calculateIncentives(
      employee: employee,
      requests: incentives ?? [],
      period: period,
      cycleMonth: month,
      incentiveSettings: incentiveSettings,
      ledgers: ledgers,
      overrideEarnedIncentive: overrideInput?.incentive,
    );
    final effectiveIncentive = overrideInput?.incentive ?? incentiveMetrics.totalPayableIncentive;
    final effectiveOthersEarning = overrideInput?.othersEarning ?? manualOthersEarning;
    final effectiveBonus = overrideInput?.bonus ?? manualBonus;
    final effectiveOt = overrideInput?.ot ?? manualOt;

    // Determine Carry Forward text if not manually provided
    String resolvedCarryForward = carryForward;
    if (overrideInput?.incentive == null && (resolvedCarryForward == '-' || resolvedCarryForward.isEmpty)) {
      if (incentiveMetrics.currentDeferredIncentive > 0) {
        resolvedCarryForward = '₹${incentiveMetrics.currentDeferredIncentive.toStringAsFixed(2)} (Deferred)';
      }
    }

    // 5. Loan EMI
    final loanMetrics = calculateLoanEmi(
      loan: activeLoan,
      month: month,
      settings: settings,
      customOverrideAmount: overrideInput?.companyLoan,
    );
    final effectiveSalaryAdvance = overrideInput?.salaryAdvance ?? manualSalaryAdvance;
    final effectiveOthersDeduction = overrideInput?.othersDeduction ?? manualOthersDeduction;
    final effectiveStaffWelfare = overrideInput?.staffWelfare ?? manualStaffWelfare;

    // 6. Net Salary Formula
    final gross = effectiveBasic + effectiveHra + effectiveEdu + effectiveSpecial + effectiveTravel + effectiveOther +
        effectiveIncentive + effectiveOthersEarning + effectiveBonus + effectiveOt;
    final totalDeductions = effectivePf + tax + esi + calculatedLopAmount + loanMetrics.emiAmount +
        effectiveSalaryAdvance + effectiveOthersDeduction + effectiveStaffWelfare;
    final netSalary = (gross - totalDeductions).clamp(0.0, double.infinity);

    // 7. Assemble Payroll Record
    final panNumber = employee.panNumber.isNotEmpty ? employee.panNumber : 'ANAPG6040R';
    final pfNumber = employee.pfNumber.isNotEmpty ? employee.pfNumber : '101325736568';
    final bankName = employee.bankName.isNotEmpty ? employee.bankName : 'Axis Bank';
    final bankAcctNo = employee.bankAccountNumber.isNotEmpty ? employee.bankAccountNumber : '920010047315532';
    final branch = employee.bankBranch.isNotEmpty ? employee.bankBranch : 'Ram Nagar Madipakkam';
    final ifscCode = employee.bankIfsc.isNotEmpty ? employee.bankIfsc : 'UTIB0003876';

    var record = PayrollRecord(
      id: 0,
      employeeId: employee.id,
      employeeUuid: employee.employeeUuid,
      employeeCode: employee.employeeId,
      employeeName: employee.fullName,
      month: month,
      presentDays: attendanceResult.presentCount,
      lateDays: attendanceResult.lateCount,
      absentDays: attendanceResult.absentCount,
      leaveDays: attendanceResult.onLeaveCount,
      weeklyOffCount: attendanceResult.weeklyOffCount,

      designation: employee.designation,
      department: employee.department,
      emailId: employee.emailAddress,
      panNumber: panNumber,
      pfNumber: pfNumber,
      esiNumber: employee.esiNumber,
      bankName: bankName,
      bankAcctNo: bankAcctNo,
      branch: branch,
      ifscCode: ifscCode,

      basicPay: double.parse(effectiveBasic.toStringAsFixed(2)),
      hra: double.parse(effectiveHra.toStringAsFixed(2)),
      educationAllowance: double.parse(effectiveEdu.toStringAsFixed(2)),
      specialAllowance: double.parse(effectiveSpecial.toStringAsFixed(2)),
      travelAllowance: double.parse(effectiveTravel.toStringAsFixed(2)),
      otherAllowance: double.parse(effectiveOther.toStringAsFixed(2)),

      incentive: double.parse(effectiveIncentive.toStringAsFixed(2)),
      carryForward: resolvedCarryForward,
      othersEarning: effectiveOthersEarning,
      cumulativeIncentive: double.parse(incentiveMetrics.cumulativeTotal.toStringAsFixed(2)),
      bonus: effectiveBonus,
      ot: effectiveOt,

      pf: double.parse(effectivePf.toStringAsFixed(2)),
      tax: double.parse(tax.toStringAsFixed(2)),
      esi: double.parse(esi.toStringAsFixed(2)),

      lop: calculatedLopAmount,
      companyLoan: double.parse(loanMetrics.emiAmount.toStringAsFixed(2)),
      loanDescription: loanMetrics.loanDescription,
      salaryAdvance: effectiveSalaryAdvance,
      advanceDescription: advanceDescription,
      othersDeduction: effectiveOthersDeduction,
      staffWelfareContribution: effectiveStaffWelfare,
      greeting: 0.0,

      netSalary: double.parse(netSalary.toStringAsFixed(2)),
      status: status,
      periodStartDate: period.startDateFormatted,
      periodEndDate: period.endDateFormatted,
      processingDate: period.processingDateFormatted,
      paymentDate: period.paymentDateFormatted,
    );

    return record.copyWithAttendanceResult(attendanceResult);
  }
}

