import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import '../domain/employee_loan.dart';
import '../domain/loan_repository.dart';

class FirebaseLoanRepository implements LoanRepository {
  final FirebaseFirestore _firestore;

  FirebaseLoanRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _loansRef =>
      _firestore.collection('employee_loans');

  EmployeeLoan _loanFromFirestore(Map<String, dynamic> map, String docId) {
    final mutableMap = Map<String, dynamic>.from(map);
    if (!mutableMap.containsKey('id') || mutableMap['id'] == null || mutableMap['id'] == 0) {
      mutableMap['id'] = docId.hashCode & 0x7FFFFFFF;
    }
    return EmployeeLoan.fromMap(mutableMap);
  }

  @override
  Future<List<EmployeeLoan>> getAllLoans() async {
    try {
      final snap = await _loansRef.get();
      final list = snap.docs.map((doc) => _loanFromFirestore(doc.data(), doc.id)).toList();
      list.sort((a, b) => b.id.compareTo(a.id));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<String> _resolveEmployeeUuid({
    int employeeId = 0,
    String employeeUuid = '',
    String employeeCode = '',
  }) async {
    final existing = employeeUuid.trim();
    if (existing.isNotEmpty) return existing;
    try {
      final code = employeeCode.trim().toUpperCase();
      if (code.isNotEmpty) {
        final s = await _firestore
            .collection('employees')
            .where('employee_code', isEqualTo: code)
            .limit(1)
            .get();
        if (s.docs.isNotEmpty) {
          return (s.docs.first.data()['employee_uuid'] ?? '').toString().trim();
        }
      }
      if (employeeId != 0) {
        final s = await _firestore
            .collection('employees')
            .where('id', isEqualTo: employeeId)
            .limit(1)
            .get();
        if (s.docs.isNotEmpty) {
          return (s.docs.first.data()['employee_uuid'] ?? '').toString().trim();
        }
      }
    } catch (_) {}
    return '';
  }

  @override
  Future<List<EmployeeLoan>> getLoansForEmployee(
    int employeeId, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    try {
      final targetUuid = (employeeUuid ?? '').trim();
      final targetCode = (employeeCode ?? '').trim().toUpperCase();
      final docsById = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};

      if (targetUuid.isNotEmpty) {
        final uuidSnap = await _loansRef.where('employee_uuid', isEqualTo: targetUuid).get();
        for (final doc in uuidSnap.docs) {
          docsById[doc.id] = doc;
        }
      }

      final snap = await _loansRef.where('employee_id', isEqualTo: employeeId).get();
      for (final doc in snap.docs) {
        final d = doc.data();
        final docUuid = (d['employee_uuid'] ?? '').toString().trim();
        final code1 = (d['employee_code'] ?? '').toString().trim().toUpperCase();
        final docCode = code1.isNotEmpty
            ? code1
            : (d['employee_custom_id'] ?? '').toString().trim().toUpperCase();
        if (targetUuid.isNotEmpty && docUuid.isNotEmpty && docUuid != targetUuid) {
          continue;
        }
        if (targetCode.isNotEmpty && docCode.isNotEmpty && docCode != targetCode) {
          continue;
        }
        docsById.putIfAbsent(doc.id, () => doc);
      }

      final list = docsById.values.map((doc) => _loanFromFirestore(doc.data(), doc.id)).toList();
      list.sort((a, b) => b.id.compareTo(a.id));
      return list;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<EmployeeLoan?> getLoanById(int id) async {
    try {
      final snap = await _loansRef.where('id', isEqualTo: id).limit(1).get();
      if (snap.docs.isNotEmpty) {
        return _loanFromFirestore(snap.docs.first.data(), snap.docs.first.id);
      }
      final all = await getAllLoans();
      return all.where((l) => l.id == id).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<EmployeeLoan?> getLoanByLoanId(String loanId) async {
    try {
      final snap = await _loansRef.where('loan_id', isEqualTo: loanId).limit(1).get();
      if (snap.docs.isNotEmpty) {
        return _loanFromFirestore(snap.docs.first.data(), snap.docs.first.id);
      }
      // Also try direct doc lookup
      final doc = await _loansRef.doc(loanId).get();
      if (doc.exists && doc.data() != null) {
        return _loanFromFirestore(doc.data()!, doc.id);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<EmployeeLoan?> getActiveLoanForEmployee(
    int employeeId,
    String month, {
    String? employeeUuid,
    String? employeeCode,
  }) async {
    try {
      final targetUuid = (employeeUuid ?? '').trim();
      final targetCode = (employeeCode ?? '').trim().toUpperCase();
      final docsById = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};

      if (targetUuid.isNotEmpty) {
        final uuidSnap = await _loansRef
            .where('employee_uuid', isEqualTo: targetUuid)
            .where('status', whereIn: ['Active', 'Approved'])
            .get();
        for (final d in uuidSnap.docs) {
          docsById[d.id] = d;
        }
      }

      final snap = await _loansRef
          .where('employee_id', isEqualTo: employeeId)
          .where('status', whereIn: ['Active', 'Approved'])
          .get();
      for (final d in snap.docs) {
        final data = d.data();
        final docUuid = (data['employee_uuid'] ?? '').toString().trim();
        final docCode = (data['employee_custom_id'] ?? data['employee_code'] ?? '').toString().trim().toUpperCase();
        if (targetUuid.isNotEmpty && docUuid.isNotEmpty && docUuid != targetUuid) {
          continue;
        }
        if (targetCode.isNotEmpty && docCode.isNotEmpty && docCode != targetCode) {
          continue;
        }
        docsById.putIfAbsent(d.id, () => d);
      }

      List<EmployeeLoan> activeLoans = docsById.values
          .map((d) => _loanFromFirestore(d.data(), d.id))
          .where((loan) => loan.actualRemainingBalance > 0)
          .toList();

      if (activeLoans.isEmpty) {
        // Fallback: search all loans for this employee
        final allEmployeeLoans = await getLoansForEmployee(
          employeeId,
          employeeUuid: employeeUuid,
          employeeCode: employeeCode,
        );
        activeLoans = allEmployeeLoans
            .where((l) => (l.status == 'Active' || l.status == 'Approved') && l.actualRemainingBalance > 0)
            .toList();
      }

      if (activeLoans.isEmpty) return null;

      // Check if there is an active/approved loan matching this deduction month
      for (final loan in activeLoans) {
        if (loan.scheduleMonths.any((m) => m.trim().toLowerCase() == month.trim().toLowerCase())) {
          return loan;
        }
      }

      // Default to the first active/approved loan with remaining balance
      return activeLoans.first;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveLoan(EmployeeLoan loan) async {
    try {
      final resolvedUuid = await _resolveEmployeeUuid(
        employeeId: loan.employeeId,
        employeeUuid: loan.employeeUuid,
        employeeCode: loan.employeeCustomId,
      );
      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      final numericId = loan.id != 0 ? loan.id : (docId.hashCode & 0x7FFFFFFF);
      final updatedLoan = loan.copyWith(
        id: numericId,
        employeeUuid: resolvedUuid.isNotEmpty ? resolvedUuid : loan.employeeUuid,
      );
      final map = updatedLoan.toMap();
      map['id'] = numericId;
      map['updated_at'] = FieldValue.serverTimestamp();
      await _loansRef.doc(docId).set(map, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> deleteLoan(int id) async {
    try {
      final snap = await _loansRef.where('id', isEqualTo: id).get();
      for (final doc in snap.docs) {
        await doc.reference.delete();
      }
    } catch (_) {}
  }

  @override
  Future<void> updateLoanBalance(String loanId, double deductionAmount) async {
    try {
      final loan = await getLoanByLoanId(loanId);
      if (loan == null) return;

      final newBalance = (loan.actualRemainingBalance - deductionAmount).clamp(0.0, loan.totalRepayableAmount);
      final newStatus = newBalance <= 0.01 ? 'Closed' : loan.status;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      await _loansRef.doc(docId).update({
        'remaining_balance': newBalance,
        'status': newStatus,
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> recordRepayment({
    required String loanId,
    required String payrollId,
    required String month,
    required double amount,
    required String paymentDate,
    String referenceNote = '',
    String paymentType = 'Salary Deduction',
    String paymentMode = 'Payroll',
    String receivedBy = '',
  }) async {
    try {
      final loan = await getLoanByLoanId(loanId);
      if (loan == null) return;

      // Idempotency: check if this payroll repayment is already recorded
      if (payrollId.isNotEmpty && payrollId != 'DIRECT_PAYMENT') {
        final alreadyRecorded = loan.repayments.any(
          (r) => r.payrollId == payrollId || (r.month == month && r.payrollId == payrollId),
        );
        if (alreadyRecorded) {
          return; // Do not deduct twice!
        }
      }

      final newRepayment = LoanRepayment(
        repaymentId: 'REP_${DateTime.now().millisecondsSinceEpoch}',
        payrollId: payrollId,
        month: month,
        amount: amount,
        paymentDate: paymentDate.isNotEmpty ? paymentDate : DateFormat('yyyy-MM-dd').format(DateTime.now()),
        referenceNote: referenceNote.isNotEmpty ? referenceNote : 'Payroll deduction for $month',
        createdAt: DateTime.now().toIso8601String(),
        paymentType: paymentType,
        paymentMode: paymentMode,
        receivedBy: receivedBy,
      );

      final updatedRepayments = [...loan.repayments, newRepayment];
      final totalRepaid = updatedRepayments.fold<double>(0.0, (total, r) => total + r.amount);
      final newBalance = (loan.totalRepayableAmount - totalRepaid).clamp(0.0, loan.totalRepayableAmount);
      final newStatus = newBalance <= 0.01 ? 'Closed' : loan.status;

      // Evaluate tenure auto-extension
      final updatedLoanModel = loan.copyWith(
        repayments: updatedRepayments,
        remainingBalance: newBalance,
      );
      final newTotalTenure = updatedLoanModel.totalTenureMonths;
      final newLastMonth = updatedLoanModel.effectiveLastDeductionMonth;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      await _loansRef.doc(docId).update({
        'repayments': updatedRepayments.map((r) => r.toMap()).toList(),
        'remaining_balance': newBalance,
        'status': newStatus,
        'installments': newTotalTenure,
        'original_installments': loan.baseInstallments,
        'last_deduction_month': newLastMonth,
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> recordDirectPayment({
    required String loanId,
    required double amount,
    required String month,
    required String paymentDate,
    String paymentMode = 'Cash',
    String referenceNote = '',
    String receivedBy = 'Admin',
  }) async {
    return recordRepayment(
      loanId: loanId,
      payrollId: 'DIRECT_PAYMENT',
      month: month,
      amount: amount,
      paymentDate: paymentDate,
      referenceNote: referenceNote.isNotEmpty
          ? referenceNote
          : 'Direct payment of ₹${amount.toStringAsFixed(0)} ($paymentMode) to $receivedBy for $month',
      paymentType: 'Direct Payment',
      paymentMode: paymentMode,
      receivedBy: receivedBy,
    );
  }

  @override
  Future<void> changeLoanStatus(int id, String status) async {
    try {
      final snap = await _loansRef.where('id', isEqualTo: id).get();
      for (final doc in snap.docs) {
        await doc.reference.update({
          'status': status,
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
    } catch (_) {}
  }

  @override
  Future<String> approveLoan({
    required int id,
    required String approverName,
    required String approverRole,
    int? installments,
    double? emiAmount,
    double? totalRepayableAmount,
    String? firstDeductionMonth,
    String? lastDeductionMonth,
  }) async {
    try {
      final loan = await getLoanById(id);
      if (loan == null) return '';

      const nextStatus = 'Approved';

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final updateData = <String, dynamic>{
        'status': nextStatus,
        'approved_by': approverName,
        'approval_date': todayStr,
        'updated_at': FieldValue.serverTimestamp(),
      };

      if (installments != null && installments > 0) {
        updateData['installments'] = installments;
        if (emiAmount != null && emiAmount > 0) {
          updateData['emi_amount'] = emiAmount;
        }
        if (totalRepayableAmount != null && totalRepayableAmount > 0) {
          updateData['total_repayable_amount'] = totalRepayableAmount;
          updateData['remaining_balance'] = totalRepayableAmount;
        }
        if (firstDeductionMonth != null && firstDeductionMonth.isNotEmpty) {
          updateData['first_deduction_month'] = firstDeductionMonth;
        }
        if (lastDeductionMonth != null && lastDeductionMonth.isNotEmpty) {
          updateData['last_deduction_month'] = lastDeductionMonth;
        }
      }

      await _loansRef.doc(docId).update(updateData);

      return nextStatus;
    } catch (_) {
      return '';
    }
  }

  @override
  Future<void> disburseLoan(int id, String disbursementDate) async {
    try {
      final loan = await getLoanById(id);
      if (loan == null) return;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      await _loansRef.doc(docId).update({
        'status': 'Active',
        'disbursement_date': disbursementDate,
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> rejectLoan(int id, String reason) async {
    try {
      final loan = await getLoanById(id);
      if (loan == null) return;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      await _loansRef.doc(docId).update({
        'status': 'Rejected',
        'remarks': reason,
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> submitEmiPauseRequest(LoanEmiPauseRequest request) async {
    try {
      final loan = await getLoanByLoanId(request.loanId);
      if (loan == null) return;

      final resolvedUuid = request.employeeUuid.isNotEmpty
          ? request.employeeUuid
          : (loan.employeeUuid.isNotEmpty
              ? loan.employeeUuid
              : await _resolveEmployeeUuid(
                  employeeId: request.employeeId,
                  employeeCode: loan.employeeCustomId,
                ));
      final enrichedRequest = resolvedUuid.isNotEmpty && request.employeeUuid.isEmpty
          ? request.copyWith(employeeUuid: resolvedUuid)
          : request;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      // Replace existing request for same month if pending or append new
      final updatedList = loan.pauseRequests.where((r) => r.requestId != enrichedRequest.requestId && r.month.trim().toLowerCase() != enrichedRequest.month.trim().toLowerCase()).toList();
      updatedList.add(enrichedRequest);

      await _loansRef.doc(docId).update({
        'pause_requests': updatedList.map((r) => r.toMap()).toList(),
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> reviewEmiPauseRequest({
    required String loanId,
    required String requestId,
    required String status,
    required String reviewedBy,
    String? adminRemarks,
    double? approvedAmount,
  }) async {
    try {
      final loan = await getLoanByLoanId(loanId);
      if (loan == null) return;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      final nowStr = DateTime.now().toIso8601String();

      final updatedList = loan.pauseRequests.map((r) {
        if (r.requestId == requestId || (r.month.trim().isNotEmpty && r.requestId.isEmpty)) {
          return r.copyWith(
            status: status,
            reviewedBy: reviewedBy,
            reviewedAt: nowStr,
            adminRemarks: adminRemarks ?? r.adminRemarks,
            approvedAmount: approvedAmount ?? r.approvedAmount,
          );
        }
        return r;
      }).toList();

      final updatedLoan = loan.copyWith(pauseRequests: updatedList);
      final newTotalTenure = updatedLoan.totalTenureMonths;
      final newLastMonth = updatedLoan.effectiveLastDeductionMonth;

      await _loansRef.doc(docId).update({
        'pause_requests': updatedList.map((r) => r.toMap()).toList(),
        'installments': newTotalTenure,
        'original_installments': loan.baseInstallments,
        'last_deduction_month': newLastMonth,
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> markPauseRequestRecovered({
    required String loanId,
    required String requestId,
  }) async {
    try {
      final loan = await getLoanByLoanId(loanId);
      if (loan == null) return;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      final updatedList = loan.pauseRequests.map((r) {
        if (r.requestId == requestId) {
          return r.copyWith(isRecovered: true);
        }
        return r;
      }).toList();

      await _loansRef.doc(docId).update({
        'pause_requests': updatedList.map((r) => r.toMap()).toList(),
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> cancelEmiPauseRequest({
    required String loanId,
    required String requestId,
  }) async {
    try {
      final loan = await getLoanByLoanId(loanId);
      if (loan == null) return;

      final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
      final updatedList = loan.pauseRequests.map((r) {
        if (r.requestId == requestId) {
          return r.copyWith(status: 'Cancelled');
        }
        return r;
      }).toList();

      await _loansRef.doc(docId).update({
        'pause_requests': updatedList.map((r) => r.toMap()).toList(),
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<List<LoanEmiPauseRequest>> getAllPendingPauseRequests() async {
    try {
      final all = await getAllLoans();
      final List<LoanEmiPauseRequest> pending = [];
      for (final loan in all) {
        for (final req in loan.pauseRequests) {
          if (req.status.trim().toLowerCase() == 'pending') {
            pending.add(req);
          }
        }
      }
      pending.sort((a, b) => b.requestedAt.compareTo(a.requestedAt));
      return pending;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> configureTenureExtension({
    required String loanId,
    required int extensionInstallments,
    required double extensionEmiAmount,
    required String extensionStartMonth,
    required String extensionApprovedBy,
    required String extensionApprovalDate,
    required String extensionRemarks,
    double extensionInterestRate = 0.0,
  }) async {
    try {
      final loan = await getLoanByLoanId(loanId);
      if (loan == null) return;

      final totalInterest = extensionInterestRate > 0
          ? (loan.actualRemainingBalance * (extensionInterestRate / 100.0))
          : 0.0;
      final newTotalRepayable = loan.totalRepayableAmount + totalInterest;
      final newRemainingBalance = loan.actualRemainingBalance + totalInterest;

      final updatedLoan = loan.copyWith(
        extensionInstallments: extensionInstallments,
        extensionEmiAmount: extensionEmiAmount,
        extensionStartMonth: extensionStartMonth,
        extensionApprovedBy: extensionApprovedBy,
        extensionApprovalDate: extensionApprovalDate,
        extensionRemarks: extensionRemarks,
        extensionInterestRate: extensionInterestRate,
        totalRepayableAmount: newTotalRepayable,
        remainingBalance: newRemainingBalance,
      );

      final newTotalTenure = updatedLoan.totalTenureMonths;
      final newLastMonth = updatedLoan.effectiveLastDeductionMonth;

      final updateData = <String, dynamic>{
        'extension_installments': extensionInstallments,
        'extension_emi_amount': extensionEmiAmount,
        'extension_start_month': extensionStartMonth,
        'extension_approved_by': extensionApprovedBy,
        'extension_approval_date': extensionApprovalDate,
        'extension_remarks': extensionRemarks,
        'extension_interest_rate': extensionInterestRate,
        'total_repayable_amount': newTotalRepayable,
        'remaining_balance': newRemainingBalance,
        'installments': newTotalTenure,
        'original_installments': loan.baseInstallments,
        'last_deduction_month': newLastMonth,
        'status': 'Active',
        'updated_at': FieldValue.serverTimestamp(),
      };

      final snap = await _loansRef.where('loan_id', isEqualTo: loanId).limit(1).get();
      if (snap.docs.isNotEmpty) {
        await snap.docs.first.reference.update(updateData);
      } else {
        final docId = loan.loanId.isNotEmpty ? loan.loanId : 'loan_${loan.id}';
        await _loansRef.doc(docId).set(updateData, SetOptions(merge: true));
      }
    } catch (_) {}
  }
}
