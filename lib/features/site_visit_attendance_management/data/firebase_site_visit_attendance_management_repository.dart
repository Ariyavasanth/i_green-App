import 'package:cloud_firestore/cloud_firestore.dart';
import '../../site_visit_attendance/domain/site_visit_record.dart';
import '../domain/site_visit_attendance_management_repository.dart';

class FirebaseSiteVisitAttendanceManagementRepository
    implements SiteVisitAttendanceManagementRepository {
  final FirebaseFirestore? _customFirestore;
  final Map<String, List<SiteVisitRecord>> _dateCache = {};

  FirebaseSiteVisitAttendanceManagementRepository({FirebaseFirestore? firestore})
      : _customFirestore = firestore;

  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _visitsRef =>
      _firestore.collection('site_visit_records');

  @override
  void clearCache() {
    _dateCache.clear();
  }

  String _normalizeDateKey(String dateStr) {
    if (dateStr.isEmpty) return '';
    final parts = dateStr.replaceAll('/', '-').split('-');
    if (parts.length == 3) {
      if (parts[0].length == 4) {
        return '${parts[2].padLeft(2, '0')}-${parts[1].padLeft(2, '0')}-${parts[0]}';
      } else if (parts[2].length == 4) {
        return '${parts[0].padLeft(2, '0')}-${parts[1].padLeft(2, '0')}-${parts[2]}';
      }
    }
    return dateStr.trim();
  }

  List<String> _expandDateVariants(String dateStr) {
    final variants = <String>{dateStr.trim()};
    final parts = dateStr.replaceAll('/', '-').split('-');
    if (parts.length == 3) {
      if (parts[0].length == 4) {
        final y = parts[0];
        final m = parts[1].padLeft(2, '0');
        final d = parts[2].padLeft(2, '0');
        variants.add('$d-$m-$y');
        variants.add('$y-$m-$d');
        variants.add('$d/$m/$y');
      } else if (parts[2].length == 4) {
        final d = parts[0].padLeft(2, '0');
        final m = parts[1].padLeft(2, '0');
        final y = parts[2];
        variants.add('$d-$m-$y');
        variants.add('$y-$m-$d');
        variants.add('$d/$m/$y');
      }
    }
    return variants.toList();
  }

  @override
  Future<void> deleteSiteVisit(int id) async {
    try {
      clearCache();
      final snap = await _visitsRef.where('id', isEqualTo: id).limit(1).get();
      if (snap.docs.isNotEmpty) {
        await snap.docs.first.reference.delete();
        return;
      }
      await _visitsRef.doc(id.toString()).delete();
    } catch (_) {}
  }

  @override
  Future<List<SiteVisitRecord>> getSiteVisitsForDates({
    required List<String> dates,
    int? employeeId,
    String? siteName,
  }) async {
    try {
      final normalizedRequested = dates.map(_normalizeDateKey).where((d) => d.isNotEmpty).toSet();
      final uncachedDates = normalizedRequested.where((d) => !_dateCache.containsKey(d)).toList();

      if (uncachedDates.isNotEmpty) {
        final allVariants = <String>{};
        for (final d in uncachedDates) {
          allVariants.addAll(_expandDateVariants(d));
        }

        // Initialize cache slots for all uncached dates requested
        for (final d in uncachedDates) {
          _dateCache.putIfAbsent(d, () => []);
        }

        final variantList = allVariants.toList();
        for (var i = 0; i < variantList.length; i += 30) {
          final chunk = variantList.sublist(i, (i + 30).clamp(0, variantList.length));
          final snap = await _visitsRef.where('visit_date', whereIn: chunk).get();

          for (final doc in snap.docs) {
            final record = SiteVisitRecord.fromMap({
              ...doc.data(),
              'id': int.tryParse(doc.id.replaceAll(RegExp(r'\D'), '')) ??
                  (doc.id.hashCode & 0x7fffffff),
            });
            final norm = _normalizeDateKey(record.visitDate);
            _dateCache.putIfAbsent(norm, () => []);
            if (!_dateCache[norm]!.any((r) => r.id == record.id)) {
              _dateCache[norm]!.add(record);
            }
          }
        }
      }

      final List<SiteVisitRecord> results = [];
      for (final d in normalizedRequested) {
        if (_dateCache.containsKey(d)) {
          results.addAll(_dateCache[d]!);
        }
      }

      var filtered = results;
      if (employeeId != null) {
        filtered = filtered.where((v) => v.employeeId == employeeId).toList();
      }
      if (siteName != null && siteName.trim().isNotEmpty) {
        final q = siteName.trim().toLowerCase();
        filtered = filtered.where((v) => v.siteName.toLowerCase().contains(q)).toList();
      }

      filtered.sort((a, b) {
        final byDate = b.visitDate.compareTo(a.visitDate);
        if (byDate != 0) return byDate;
        return b.visitTime.compareTo(a.visitTime);
      });

      return filtered;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<SiteVisitRecord>> getAllSiteVisits({
    String? visitDate,
    int? employeeId,
    String? siteName,
    List<String>? visitDates,
  }) async {
    if (visitDates != null && visitDates.isNotEmpty) {
      return getSiteVisitsForDates(
        dates: visitDates,
        employeeId: employeeId,
        siteName: siteName,
      );
    }
    if (visitDate != null && visitDate.isNotEmpty) {
      return getSiteVisitsForDates(
        dates: [visitDate],
        employeeId: employeeId,
        siteName: siteName,
      );
    }
    try {
      QuerySnapshot<Map<String, dynamic>> snap = await _visitsRef.get();
      var visits = snap.docs
          .map((doc) => SiteVisitRecord.fromMap({
                ...doc.data(),
                'id': int.tryParse(doc.id.replaceAll(RegExp(r'\D'), '')) ??
                    (doc.id.hashCode & 0x7fffffff),
              }))
          .toList();
      if (employeeId != null) {
        visits = visits.where((v) => v.employeeId == employeeId).toList();
      }
      if (siteName != null && siteName.trim().isNotEmpty) {
        final q = siteName.trim().toLowerCase();
        visits = visits.where((v) => v.siteName.toLowerCase().contains(q)).toList();
      }
      visits.sort((a, b) {
        final byDate = b.visitDate.compareTo(a.visitDate);
        if (byDate != 0) return byDate;
        return b.visitTime.compareTo(a.visitTime);
      });
      return visits;
    } catch (_) {
      return [];
    }
  }
}
