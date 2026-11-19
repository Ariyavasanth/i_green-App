import '../../site_visit_attendance/domain/site_visit_record.dart';

abstract class SiteVisitAttendanceManagementRepository {
  Future<List<SiteVisitRecord>> getAllSiteVisits({
    String? visitDate,
    int? employeeId,
    String? siteName,
    List<String>? visitDates,
  });

  Future<List<SiteVisitRecord>> getSiteVisitsForDates({
    required List<String> dates,
    int? employeeId,
    String? siteName,
  });

  void clearCache();

  Future<void> deleteSiteVisit(int id);
}
