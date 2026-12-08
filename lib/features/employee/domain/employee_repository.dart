import 'dart:typed_data';

import 'candidate_response.dart';
import 'correction_request.dart';
import 'employee.dart';
import 'registration_link.dart';
import '../../organization/domain/column_preference.dart';

abstract class EmployeeRepository {
  Stream<Employee?> watchEmployee(String emailOrId);
  Future<List<Employee>> getEmployees({bool forceRefresh = false});
  Future<List<Employee>> getAllEmployees({bool forceRefresh = false});
  Future<Employee?> getEmployeeById(int id);
  Future<Employee?> getEmployeeByUid(String uid);
  Future<Employee?> getEmployeeByUuid(String uuid);
  Future<Employee> addEmployee(Employee employee);
  Future<void> updateEmployee(Employee employee);
  Future<void> updateBulkLeavePolicy({
    required List<int> employeeIds,
    required String leaveType,
    required double allowedLeaves,
    required String leaveAllocationFrequency,
    required bool requiresLeaveApproval,
    String? effectiveDate,
  });
  Future<void> deleteEmployee(int id, {String? employeeUid, String? employeeCode});
  Future<EmployeePhotoAsset> uploadEmployeeProfileImage({
    required String employeeId,
    required String role,
    required Uint8List imageBytes,
    required String fileName,
    required String mimeType,
  });

  Future<RegistrationLink> createRegistrationLink({
    required String generatedBy,
    String? organizationName,
    String? department,
    String? designation,
    bool isExperienceMandatory = false,
    String? referredBy,
    String? referredByMobile,
    String? referredByEmployeeId,
  });
  Future<List<RegistrationLink>> getRegistrationLinks();
  Stream<List<RegistrationLink>> watchRegistrationLinks();
  Future<RegistrationLink?> getRegistrationLinkById(String linkId);
  Future<void> updateRegistrationLinkStatus({
    required String linkId,
    required String linkStatus,
    String? candidateId,
  });
  Future<Employee> submitEmployeeRegistration({
    required String linkId,
    required Employee employeeData,
    bool isSubmit = true,
  });
  Future<Employee> submitCandidateRegistration({
    required String linkId,
    required Employee candidateData,
  });
  Future<Employee> updateCandidateResponse({
    required String linkId,
    required String candidateId,
    required Employee employeeData,
  });
  Future<Employee> convertCandidateToEmployee({
    required String linkId,
    required Employee employeeData,
  });

  Future<CandidateResponse?> getCandidateResponseByLinkId(String linkId);
  Future<CandidateResponse?> getCandidateResponseByCandidateId(
    String candidateId,
  );
  Future<List<CandidateResponse>> getCandidateResponses();
  Stream<List<CandidateResponse>> watchCandidateResponses();

  // Candidate Correction Requests
  Future<String> createCorrectionRequest({
    required String candidateId,
    required String linkId,
    required String candidateResponseId,
    required String remarks,
    required String requestedBy,
    bool allowEditing = true,
    Duration validity = const Duration(days: 7),
  });
  Future<CorrectionRequest?> validateCorrectionToken(String rawToken);
  Future<CandidateResponse?> getCandidateResponseForCorrection(String rawToken);
  Future<List<CorrectionRequest>> getCorrectionRequestsForCandidate(
    String candidateId,
  );
  Future<bool> submitCandidateCorrection({
    required String rawToken,
    required Employee updatedEmployee,
  });

  Future<void> clearAllData();

  Future<ColumnPreference?> getColumnPreference(String tableId);
  Future<void> saveColumnPreference(ColumnPreference preference);

  Future<String> getNextEmployeeId({String? prefix});

  Future<List<Map<String, dynamic>>> checkEmployeesWithoutAssignedSchedule();
}
