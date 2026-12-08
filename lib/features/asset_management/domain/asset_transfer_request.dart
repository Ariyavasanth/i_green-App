class AssetTransferRequest {
  const AssetTransferRequest({
    required this.id,
    required this.assetAssignmentId,
    required this.assetName,
    required this.assetTypeName,
    required this.serialNumber,
    required this.fromEmployeeId,
    this.fromEmployeeUuid = '',
    required this.fromEmployeeName,
    required this.fromEmployeeCode,
    required this.toEmployeeId,
    this.toEmployeeUuid = '',
    required this.toEmployeeName,
    required this.toEmployeeCode,
    required this.transferDate,
    required this.reason,
    this.status = 'Pending',
    this.createdAt,
    this.respondedAt,
  });

  final int id;
  final int assetAssignmentId;
  final String assetName;
  final String assetTypeName;
  final String serialNumber;
  final int fromEmployeeId;
  final String fromEmployeeUuid;
  final String fromEmployeeName;
  final String fromEmployeeCode;
  final int toEmployeeId;
  final String toEmployeeUuid;
  final String toEmployeeName;
  final String toEmployeeCode;
  final String transferDate;
  final String reason;
  final String status;
  final String? createdAt;
  final String? respondedAt;

  AssetTransferRequest copyWith({
    int? id,
    int? assetAssignmentId,
    String? assetName,
    String? assetTypeName,
    String? serialNumber,
    int? fromEmployeeId,
    String? fromEmployeeUuid,
    String? fromEmployeeName,
    String? fromEmployeeCode,
    int? toEmployeeId,
    String? toEmployeeUuid,
    String? toEmployeeName,
    String? toEmployeeCode,
    String? transferDate,
    String? reason,
    String? status,
    String? createdAt,
    String? respondedAt,
  }) =>
      AssetTransferRequest(
        id: id ?? this.id,
        assetAssignmentId: assetAssignmentId ?? this.assetAssignmentId,
        assetName: assetName ?? this.assetName,
        assetTypeName: assetTypeName ?? this.assetTypeName,
        serialNumber: serialNumber ?? this.serialNumber,
        fromEmployeeId: fromEmployeeId ?? this.fromEmployeeId,
        fromEmployeeUuid: fromEmployeeUuid ?? this.fromEmployeeUuid,
        fromEmployeeName: fromEmployeeName ?? this.fromEmployeeName,
        fromEmployeeCode: fromEmployeeCode ?? this.fromEmployeeCode,
        toEmployeeId: toEmployeeId ?? this.toEmployeeId,
        toEmployeeUuid: toEmployeeUuid ?? this.toEmployeeUuid,
        toEmployeeName: toEmployeeName ?? this.toEmployeeName,
        toEmployeeCode: toEmployeeCode ?? this.toEmployeeCode,
        transferDate: transferDate ?? this.transferDate,
        reason: reason ?? this.reason,
        status: status ?? this.status,
        createdAt: createdAt ?? this.createdAt,
        respondedAt: respondedAt ?? this.respondedAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'asset_assignment_id': assetAssignmentId,
        'asset_name': assetName,
        'asset_type_name': assetTypeName,
        'serial_number': serialNumber,
        'from_employee_id': fromEmployeeId,
        if (fromEmployeeUuid.isNotEmpty) 'from_employee_uuid': fromEmployeeUuid,
        'from_employee_name': fromEmployeeName,
        'from_employee_code': fromEmployeeCode,
        'to_employee_id': toEmployeeId,
        if (toEmployeeUuid.isNotEmpty) 'to_employee_uuid': toEmployeeUuid,
        'to_employee_name': toEmployeeName,
        'to_employee_code': toEmployeeCode,
        'transfer_date': transferDate,
        'reason': reason,
        'status': status,
        'created_at': createdAt,
        'responded_at': respondedAt,
      };

  factory AssetTransferRequest.fromMap(Map<String, dynamic> map, [String? docId]) {
    int asInt(dynamic value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;
    return AssetTransferRequest(
      id: asInt(map['id']) != 0 ? asInt(map['id']) : (docId?.hashCode ?? 0) & 0x7fffffff,
      assetAssignmentId: asInt(map['asset_assignment_id']),
      assetName: map['asset_name'] as String? ?? '',
      assetTypeName: map['asset_type_name'] as String? ?? '',
      serialNumber: map['serial_number'] as String? ?? '',
      fromEmployeeId: asInt(map['from_employee_id']),
      fromEmployeeUuid: (map['from_employee_uuid'] ?? '').toString().trim(),
      fromEmployeeName: map['from_employee_name'] as String? ?? '',
      fromEmployeeCode: map['from_employee_code'] as String? ?? '',
      toEmployeeId: asInt(map['to_employee_id']),
      toEmployeeUuid: (map['to_employee_uuid'] ?? '').toString().trim(),
      toEmployeeName: map['to_employee_name'] as String? ?? '',
      toEmployeeCode: map['to_employee_code'] as String? ?? '',
      transferDate: map['transfer_date'] as String? ?? '',
      reason: map['reason'] as String? ?? '',
      status: map['status'] as String? ?? 'Pending',
      createdAt: map['created_at'] as String?,
      respondedAt: map['responded_at'] as String?,
    );
  }
}
