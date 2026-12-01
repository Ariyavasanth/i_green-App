import 'saved_location.dart';

abstract class SavedLocationRepository {
  Stream<List<SavedLocation>> watchSavedLocations(int employeeId);

  Future<void> upsertLocation(SavedLocation location);

  Future<void> toggleFavorite(String id, bool isFavorite, {String? label});

  Future<void> deleteLocation(String id);
}
