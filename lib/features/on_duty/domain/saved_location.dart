class SavedLocation {
  final String id;
  final int employeeId;
  final String label;
  final String placeName;
  final String address;
  final double latitude;
  final double longitude;
  final int radius;
  final bool isFavorite;
  final DateTime lastUsedAt;

  const SavedLocation({
    required this.id,
    required this.employeeId,
    required this.label,
    required this.placeName,
    required this.address,
    required this.latitude,
    required this.longitude,
    this.radius = 200,
    this.isFavorite = false,
    required this.lastUsedAt,
  });

  String get displayTitle => label.trim().isNotEmpty ? label.trim() : placeName;

  SavedLocation copyWith({
    String? id,
    int? employeeId,
    String? label,
    String? placeName,
    String? address,
    double? latitude,
    double? longitude,
    int? radius,
    bool? isFavorite,
    DateTime? lastUsedAt,
  }) {
    return SavedLocation(
      id: id ?? this.id,
      employeeId: employeeId ?? this.employeeId,
      label: label ?? this.label,
      placeName: placeName ?? this.placeName,
      address: address ?? this.address,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      radius: radius ?? this.radius,
      isFavorite: isFavorite ?? this.isFavorite,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'employee_id': employeeId,
      'label': label,
      'place_name': placeName,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'radius': radius,
      'is_favorite': isFavorite,
      'last_used_at': lastUsedAt.toIso8601String(),
    };
  }

  factory SavedLocation.fromMap(Map<String, dynamic> map, {String? docId}) {
    final latVal = map['latitude'];
    final lngVal = map['longitude'];
    final radVal = map['radius'];
    final empVal = map['employee_id'];
    return SavedLocation(
      id: (docId ?? map['id'] ?? '').toString(),
      employeeId: empVal is int ? empVal : (int.tryParse(empVal?.toString() ?? '') ?? 0),
      label: (map['label'] ?? '').toString(),
      placeName: (map['place_name'] ?? '').toString(),
      address: (map['address'] ?? '').toString(),
      latitude: latVal is num ? latVal.toDouble() : (double.tryParse(latVal?.toString() ?? '') ?? 0.0),
      longitude: lngVal is num ? lngVal.toDouble() : (double.tryParse(lngVal?.toString() ?? '') ?? 0.0),
      radius: radVal is int ? radVal : (int.tryParse(radVal?.toString() ?? '') ?? 200),
      isFavorite: map['is_favorite'] == true,
      lastUsedAt: DateTime.tryParse((map['last_used_at'] ?? '').toString()) ?? DateTime.now(),
    );
  }
}
