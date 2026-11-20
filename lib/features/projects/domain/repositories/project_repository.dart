import 'package:file_picker/file_picker.dart';

import '../models/daily_progress_entry.dart';
import '../models/deduction_entry.dart';
import '../models/eot_letter.dart';
import '../models/project_audit_log.dart';
import '../models/project_breakdown_item.dart';
import '../models/project_budget.dart';
import '../models/project_compliance_record.dart';
import '../models/project_inventory_item.dart';
import '../models/site_project.dart';

abstract class ProjectRepository {
  /// Creates a new site project, uploads attached files (if any), and saves to database.
  Future<SiteProject> createProject(
    SiteProject project, {
    Map<String, List<PlatformFile>>? filesByCategory,
  });

  /// Retrieves all site projects.
  Future<List<SiteProject>> getProjects();

  /// Real-time stream of all site projects.
  Stream<List<SiteProject>> watchProjects();

  /// Retrieves a specific site project by its ID.
  Future<SiteProject?> getProjectById(String id);

  /// Updates an existing site project, uploading newly attached files (if any),
  /// and automatically records an audit log entry if audit details are provided.
  Future<void> updateProject(
    SiteProject project, {
    Map<String, List<PlatformFile>>? filesByCategory,
    String? auditNote,
    String? auditEmployeeId,
    String? auditEmployeeName,
    String? auditDesignation,
  });

  /// Updates the project breakdown (materials and services) for a project.
  Future<void> updateProjectBreakdown({
    required String projectId,
    required List<ProjectBreakdownItem> materials,
    required List<ProjectBreakdownItem> services,
    String? auditEmployeeId,
    String? auditEmployeeName,
    String? auditDesignation,
    String? auditNote,
  });

  /// Updates or approves the project budget.
  Future<void> updateProjectBudget({
    required String projectId,
    required ProjectBudget budget,
    double contractValue = 0.0,
    String? auditEmployeeId,
    String? auditEmployeeName,
    String? auditDesignation,
    String? auditNote,
  });

  /// Deletes a site project by its ID.
  Future<void> deleteProject(String id);

  /// Retrieves the list of available tender types.
  Future<List<String>> getTenderTypes();

  /// Retrieves the next project sequence number for code generation.
  Future<int> getNextProjectSequence();

  /// Retrieves the full audit history for a given project.
  Future<List<ProjectAuditLog>> getProjectAuditLogs(String projectId);

  /// Records an audit log entry for a project.
  Future<void> addAuditLog(ProjectAuditLog log);

  // ── Daily Progress ──
  Stream<List<DailyProgressEntry>> watchDailyProgress(String projectCode);
  Future<void> addDailyProgress(DailyProgressEntry entry);
  Future<void> approveDailyProgress(String entryId, String approvedBy);

  // ── Project Inventory ──
  Stream<List<ProjectInventoryItem>> watchProjectInventory(String projectCode);
  Future<void> updateProjectInventory(ProjectInventoryItem item);
  Future<void> deleteProjectInventory(String id, String projectCode);

  // ── Compliance (Permissions, Insurance, Incidents) ──
  Stream<List<ProjectPermission>> watchPermissions(String projectCode);
  Future<void> addPermission(ProjectPermission permission, [PlatformFile? file]);
  Future<void> deletePermission(String id, String projectCode);

  Stream<List<ProjectInsurance>> watchInsurance(String projectCode);
  Future<void> addInsurance(ProjectInsurance insurance, [PlatformFile? file]);
  Future<void> deleteInsurance(String id, String projectCode);

  Stream<List<IncidentLogEntry>> watchIncidents(String projectCode);
  Future<void> addIncident(IncidentLogEntry incident, [dynamic photoFileOrFiles]);
  Future<void> deleteIncident(String id, String projectCode);

  // ── Project Completion and M-Book ──
  /// Records project completion date, uploads M-Book (Measurement Book) photo(s),
  /// and automatically timestamps the entry.
  Future<void> recordProjectCompletion({
    required String projectId,
    required DateTime completionDate,
    required List<PlatformFile> mBookPhotos,
    String? recordedBy,
    String? remarks,
  });

  // ── Extension of Time (EOT) Letters ──
  Stream<List<EotLetter>> watchEotLetters(String projectCode);

  Future<void> addEotLetter({
    required String projectId,
    required EotLetter letter,
    required PlatformFile file,
    String? auditEmployeeId,
    String? auditEmployeeName,
  });

  Future<void> deleteEotLetter({
    required String projectId,
    required String letterId,
  });

  // ── Payment Received & Completion Certificate Automation ──
  /// Records payment received, calculates 30-day completion certificate deadline,
  /// creates a follow-up task, and notifies the project team.
  Future<void> recordPaymentReceived({
    required String projectId,
    required double amount,
    DateTime? paymentDate,
    String? remarks,
    List<DeductionEntry>? deductions,
    String? recordedBy,
    String? recordedByName,
  });

  /// Uploads completion certificate, stores in Company Document Vault under Experience Certificates,
  /// updates project record, and marks the follow-up task as completed.
  Future<void> uploadCompletionCertificate({
    required String projectId,
    required PlatformFile file,
    required String title,
    String? remarks,
    String? uploadedBy,
    String? uploadedByName,
  });

  // ── Project Divisions Master Data ──
  /// Stream of all project divisions (default predefined divisions + custom master divisions from database).
  Stream<List<String>> watchDivisions();

  /// Retrieves the list of all divisions.
  Future<List<String>> getDivisions();

  /// Adds a new division to master data. Throws an exception if duplicate or invalid.
  Future<String> addDivision(String divisionName);

  /// Removes a custom division from master data.
  Future<void> deleteDivision(String divisionName);
}
