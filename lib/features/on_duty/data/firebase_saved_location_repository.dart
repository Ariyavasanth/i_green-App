import 'package:cloud_firestore/cloud_firestore.dart';
import '../domain/saved_location.dart';
import '../domain/saved_location_repository.dart';

class FirebaseSavedLocationRepository implements SavedLocationRepository {
  final FirebaseFirestore? _customFirestore;

  FirebaseSavedLocationRepository({FirebaseFirestore? firestore}) : _customFirestore = firestore;

  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _ref => _firestore.collection('saved_locations');

  static String buildDocId(int employeeId, double lat, double lng) {
    final latKey = lat.toStringAsFixed(4).replaceAll('.', '_').replaceAll('-', 'm');
    final lngKey = lng.toStringAsFixed(4).replaceAll('.', '_').replaceAll('-', 'm');
    return '${employeeId}_${latKey}_$lngKey';
  }

  @override
  Stream<List<SavedLocation>> watchSavedLocations(int employeeId) {
    if (employeeId <= 0) {
      return Stream.value(const []);
    }
    return _ref
        .where('employee_id', isEqualTo: employeeId)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => SavedLocation.fromMap(d.data(), docId: d.id))
          .toList();
      list.sort((a, b) {
        if (a.isFavorite != b.isFavorite) {
          return a.isFavorite ? -1 : 1;
        }
        return b.lastUsedAt.compareTo(a.lastUsedAt);
      });
      return list;
    });
  }

  @override
  Future<void> upsertLocation(SavedLocation location) async {
    if (location.employeeId <= 0) return;
    final docId = location.id.trim().isNotEmpty
        ? location.id.trim()
        : buildDocId(location.employeeId, location.latitude, location.longitude);
    final docRef = _ref.doc(docId);
    final existing = await docRef.get();
    if (existing.exists) {
      final prev = SavedLocation.fromMap(existing.data()!, docId: existing.id);
      final merged = location.copyWith(
        id: docId,
        isFavorite: location.isFavorite || prev.isFavorite,
        label: location.label.trim().isNotEmpty ? location.label.trim() : prev.label,
      );
      await docRef.set(merged.toMap(), SetOptions(merge: true));
    } else {
      await docRef.set(location.copyWith(id: docId).toMap());
    }
  }

  @override
  Future<void> toggleFavorite(String id, bool isFavorite, {String? label}) async {
    if (id.trim().isEmpty) return;
    final updates = <String, dynamic>{
      'is_favorite': isFavorite,
      'last_used_at': DateTime.now().toIso8601String(),
    };
    if (label != null) {
      updates['label'] = label.trim();
    }
    await _ref.doc(id.trim()).set(updates, SetOptions(merge: true));
  }

  @override
  Future<void> deleteLocation(String id) async {
    if (id.trim().isEmpty) return;
    await _ref.doc(id.trim()).delete();
  }
}
