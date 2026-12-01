import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/firebase_saved_location_repository.dart';
import '../domain/saved_location.dart';
import '../domain/saved_location_repository.dart';

final savedLocationRepositoryProvider = Provider<SavedLocationRepository>(
  (ref) => FirebaseSavedLocationRepository(),
);

final savedLocationsProvider = StreamProvider.family<List<SavedLocation>, int>(
  (ref, employeeId) => ref.watch(savedLocationRepositoryProvider).watchSavedLocations(employeeId),
);
