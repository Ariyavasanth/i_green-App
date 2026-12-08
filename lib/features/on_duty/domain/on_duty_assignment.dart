import 'on_duty_site.dart';

class OnDutyAssignment {
  const OnDutyAssignment({
    required this.id,
    required this.employeeId,
    this.employeeUuid = '',
    this.employeeUid,
    this.employeeCode,
    this.organizationId,
    required this.employeeName,
    required this.odType,
    required this.purpose,
    required this.destination,
    this.destinationName = '',
    this.destinationAddress = '',
    this.destinationLatitude,
    this.destinationLongitude,
    this.destinationRadius = 100,
    this.sites = const [],
    required this.date,
    this.plannedStartTime = '',
    this.plannedEndTime,
    this.actualStartTime,
    this.actualEndTime,
    this.startLatitude,
    this.startLongitude,
    this.endLatitude,
    this.endLongitude,
    this.startPhoto,
    this.endPhoto,
    this.travelStartTime,
    this.reachedTime,
    this.reachedPhoto,
    this.workCompletedTime,
    String? workPhoto,
    this.workPhotos = const [],
    this.returnStartTime,
    this.officeReachedTime,
    this.startTripLatitude,
    this.startTripLongitude,
    this.reachedLatitude,
    this.reachedLongitude,
    this.workEndLatitude,
    this.workEndLongitude,
    this.returnLatitude,
    this.returnLongitude,
    this.officeLatitude,
    this.officeLongitude,
    this.travelToSiteDurationMinutes = 0,
    this.onSiteWorkDurationMinutes = 0,
    this.returnTravelDurationMinutes = 0,
    required this.status,
    this.cancellationReason,
    this.cancellationPhoto,
    this.cancelledAt,
    this.cancelledLatitude,
    this.cancelledLongitude,
    this.isPaused = false,
    this.pausedAt,
    this.pauseReason,
    this.pausePhoto,
    this.totalPausedSeconds = 0,
    this.pauseIntervals = const [],
    this.notes = '',
    this.voiceNoteText,
    this.originalVoiceText,
    this.voiceLanguage,
    required this.assignedBy,
    this.durationMinutes = 0,
    this.afterCompletionOption = 'RETURN_TO_OFFICE',
    this.startOdFromHome = false,
    this.projectCode,
    this.projectId,
    required this.createdAt,
  }) : _workPhoto = workPhoto;

  final int id;
  final int employeeId;
  final String employeeUuid;
  final String? employeeUid;
  final String? employeeCode;
  final String? organizationId;
  final String employeeName;
  final String? projectCode;
  final String? projectId;
  final String odType; // 'Customer Visit', 'Branch Visit', 'External Meeting', 'Govt Office', 'Field Work', 'Other'
  final String purpose;
  final String destination;
  final String destinationName;
  final String destinationAddress;
  final double? destinationLatitude;
  final double? destinationLongitude;
  final int destinationRadius; // Allowed geofence radius in meters (default 100)
  final List<OnDutySite> sites;
  final String date; // 'dd-MM-yyyy'
  final String plannedStartTime; // '10:00 AM'
  final String? plannedEndTime; // '04:00 PM'
  final String? actualStartTime;
  final String? actualEndTime;
  final double? startLatitude;
  final double? startLongitude;
  final double? endLatitude;
  final double? endLongitude;
  final String? startPhoto;
  final String? endPhoto;

  // Multi-step State Machine Timestamps & Photos
  final String? travelStartTime; // Step 1: Start OD Trip clicked
  final String? reachedTime; // Step 2: Reached site clicked
  final String? reachedPhoto; // Live camera photo when reached
  final String? workCompletedTime; // Step 3: Complete OD work clicked
  final String? _workPhoto; // Proof of work photo
  String? get workPhoto => _workPhoto ?? (workPhotos.isNotEmpty ? workPhotos.first : null);
  final List<String> workPhotos; // Proof of work photos (1 to 4)
  final String? returnStartTime; // Step 4: Return to office clicked
  final String? officeReachedTime; // Step 5: Came to office confirmed

  // Multi-step GPS Coordinates
  final double? startTripLatitude;
  final double? startTripLongitude;
  final double? reachedLatitude;
  final double? reachedLongitude;
  final double? workEndLatitude;
  final double? workEndLongitude;
  final double? returnLatitude;
  final double? returnLongitude;
  final double? officeLatitude;
  final double? officeLongitude;

  // Segment Durations (in minutes)
  final int travelToSiteDurationMinutes;
  final int onSiteWorkDurationMinutes;
  final int returnTravelDurationMinutes;

  final String status; // 'ASSIGNED', 'TRAVELING_TO_DESTINATION', 'IN_PROGRESS', 'REACHED_DESTINATION', 'WORK_COMPLETED', 'RETURNING_TO_OFFICE', 'COMPLETED', 'CANCELLED'
  final String? cancellationReason;
  final String? cancellationPhoto;
  final String? cancelledAt;
  final double? cancelledLatitude;
  final double? cancelledLongitude;
  final bool isPaused;
  final String? pausedAt;
  final String? pauseReason;
  final String? pausePhoto;
  final int totalPausedSeconds;
  final List<Map<String, dynamic>> pauseIntervals;
  final String notes;
  final String? voiceNoteText;
  final String? originalVoiceText;
  final String? voiceLanguage;
  final String assignedBy;
  final int durationMinutes;
  final String afterCompletionOption; // 'RETURN_TO_OFFICE', 'CHECKOUT_FROM_OD'
  final bool startOdFromHome;
  final String createdAt;

  /// Status helpers
  bool get isAssigned => status == 'ASSIGNED';
  bool get isTravelingToDestination =>
      status == 'TRAVELING_TO_DESTINATION' || (status == 'IN_PROGRESS' && reachedTime == null);
  bool get isReachedDestination => status == 'REACHED_DESTINATION';
  bool get isWorkCompleted => status == 'WORK_COMPLETED';
  bool get isReturningToOffice => status == 'RETURNING_TO_OFFICE';
  bool get isCompleted => status == 'COMPLETED';
  bool get isNotCompleted => status == 'NOT_COMPLETED';
  bool get isCancelled => status == 'CANCELLED';

  bool get isOngoing =>
      status != 'COMPLETED' && status != 'NOT_COMPLETED' && status != 'CANCELLED' && status != 'REJECTED';

  bool get isReturnToOfficeOption =>
      afterCompletionOption == 'RETURN_TO_OFFICE';
  bool get isAssignNextOdOption =>
      afterCompletionOption == 'ASSIGN_NEXT_OD';

  String? get notCompletedReason {
    if (notes.isEmpty) return null;
    if (notes.contains('Not Completed Reason:')) {
      return notes.split('Not Completed Reason:').last.trim();
    }
    if (notes.contains('Reason:')) {
      return notes.split('Reason:').last.trim();
    }
    return notes;
  }

  /// Sequential Site Visit Helpers
  List<OnDutySite> get effectiveSites {
    if (sites.isNotEmpty) return sites;
    if (destination.isNotEmpty || destinationName.isNotEmpty || destinationLatitude != null) {
      return [
        OnDutySite(
          siteId: '1',
          siteName: destinationName.isNotEmpty ? destinationName : destination,
          purpose: purpose,
          destination: destination,
          destinationAddress: destinationAddress,
          latitude: destinationLatitude,
          longitude: destinationLongitude,
          radius: destinationRadius > 0 ? destinationRadius : 100,
          status: status == 'COMPLETED'
              ? 'COMPLETED'
              : (status == 'REACHED_DESTINATION'
                  ? 'REACHED'
                  : (status == 'TRAVELING_TO_DESTINATION' || status == 'IN_PROGRESS'
                      ? 'TRAVELING'
                      : 'PENDING')),
          travelStartTime: travelStartTime,
          reachedTime: reachedTime,
          reachedPhoto: reachedPhoto ?? startPhoto,
          workCompletedTime: workCompletedTime,
          workPhoto: workPhoto ?? endPhoto,
        )
      ];
    }
    return sites;
  }

  OnDutySite? get currentSite {
    final list = effectiveSites;
    if (list.isEmpty) return null;
    for (final site in list) {
      if (!site.isCompleted) return site;
    }
    return list.last;
  }

  int get currentSiteIndex {
    final list = effectiveSites;
    if (list.isEmpty) return 0;
    final idx = list.indexWhere((s) => !s.isCompleted);
    return idx != -1 ? idx : (list.length - 1);
  }

  bool get allSitesCompleted {
    final list = effectiveSites;
    if (list.isEmpty) return true;
    return list.every((s) => s.isCompleted);
  }

  bool canStartSite(int index) {
    final list = effectiveSites;
    if (index < 0 || index >= list.length) return false;
    if (index == 0) return true;
    return list[index - 1].isCompleted;
  }

  /// Effective target coordinates for destination
  double? get effectiveDestinationLatitude => currentSite?.latitude ?? destinationLatitude ?? endLatitude;
  double? get effectiveDestinationLongitude => currentSite?.longitude ?? destinationLongitude ?? endLongitude;
  int get effectiveDestinationRadius => currentSite?.radius ?? destinationRadius;

  /// Effective display name for destination
  String get effectiveDestinationTitle {
    if (currentSite != null && currentSite!.effectiveName.isNotEmpty) {
      return currentSite!.effectiveName;
    }
    if (destinationName.isNotEmpty) return destinationName;
    if (destination.isNotEmpty) return destination;
    return 'Site Destination';
  }

  /// Effective status display label derived from status & progress milestones
  String get effectiveStatusLabel {
    final s = status.toUpperCase();
    if (s == 'COMPLETED') return 'Completed';
    if (s == 'NOT_COMPLETED') return 'Not Completed';
    if (s == 'CANCELLED') return 'Cancelled';
    if (s == 'WORK_COMPLETED' || allSitesCompleted) return 'Completed';
    if (s == 'RETURNING_TO_OFFICE' || (returnStartTime != null && officeReachedTime == null)) {
      return 'Return office from site';
    }
    if (s == 'REACHED_DESTINATION') return 'Arrived at site';
    if (s == 'TRAVELING_TO_DESTINATION') return 'Traveling to Site';

    if (sites.isNotEmpty) {
      final active = currentSite;
      if (active != null) {
        final siteNum = currentSiteIndex + 1;
        if (active.isCompleted && allSitesCompleted) return 'Completed';
        if (active.isReached) return 'Arrived at Site $siteNum (${active.effectiveName})';
        if (active.isTraveling) return 'Traveling to Site $siteNum (${active.effectiveName})';
        if (active.isPending) return 'Site $siteNum Pending (${active.effectiveName})';
      }
    }

    if (workCompletedTime != null && workCompletedTime!.isNotEmpty) {
      return 'Completed';
    }
    if (reachedTime != null && reachedTime!.isNotEmpty) {
      return 'Arrived at site';
    }
    if (travelStartTime != null && travelStartTime!.isNotEmpty) {
      return 'Traveling to Site';
    }
    if (s == 'ASSIGNED') return 'Assigned';
    return s.replaceAll('_', ' ');
  }

  /// Effective arrival photo
  String? get effectiveReachedPhoto => currentSite?.reachedPhoto ?? reachedPhoto ?? startPhoto;

  /// Effective completion photo
  String? get effectiveWorkPhoto => currentSite?.workPhoto ?? workPhoto ?? endPhoto;

  /// Effective completion proof photos list
  List<String> get effectiveWorkPhotos {
    if (currentSite != null && currentSite!.effectiveWorkPhotos.isNotEmpty) {
      return currentSite!.effectiveWorkPhotos;
    }
    if (workPhotos.isNotEmpty) return workPhotos;
    if (workPhoto != null && workPhoto!.isNotEmpty) return [workPhoto!];
    if (endPhoto != null && endPhoto!.isNotEmpty) return [endPhoto!];
    return [];
  }

  static String? _cleanTimestamp(dynamic value) {
    if (value == null) return null;
    final trimmed = value.toString().trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Verified actual OD start timestamp only (never falls back to plannedStartTime).
  String? get verifiedActualStartTime {
    final direct = _cleanTimestamp(travelStartTime) ?? _cleanTimestamp(actualStartTime);
    if (direct != null) return direct;
    if (sites.isNotEmpty) {
      return _cleanTimestamp(sites.first.travelStartTime) ??
          _cleanTimestamp(sites.first.reachedTime);
    }
    return null;
  }

  Map<String, dynamic> toMap() => {
        if (id != 0) 'id': id,
        'employee_id': employeeId,
        if (employeeUuid.isNotEmpty) 'employee_uuid': employeeUuid,
        if (employeeUid != null && employeeUid!.isNotEmpty) 'employee_uid': employeeUid,
        if (employeeCode != null && employeeCode!.isNotEmpty) 'employee_code': employeeCode,
        if (organizationId != null && organizationId!.isNotEmpty) 'organization_id': organizationId,
        'employee_name': employeeName,
        'od_type': odType,
        'purpose': purpose,
        'destination': destination,
        if (destinationName.isNotEmpty) 'destination_name': destinationName,
        if (destinationAddress.isNotEmpty) 'destination_address': destinationAddress,
        if (effectiveDestinationLatitude != null) 'destination_latitude': effectiveDestinationLatitude,
        if (effectiveDestinationLongitude != null) 'destination_longitude': effectiveDestinationLongitude,
        'destination_radius': destinationRadius,
        'sites': sites.map((s) => s.toMap()).toList(),
        'date': date,
        'planned_start_time': plannedStartTime,
        'planned_end_time': plannedEndTime,
        'actual_start_time': _cleanTimestamp(actualStartTime) ?? _cleanTimestamp(travelStartTime),
        'actual_end_time': _cleanTimestamp(actualEndTime) ?? _cleanTimestamp(officeReachedTime) ?? _cleanTimestamp(workCompletedTime),
        'start_latitude': startLatitude ?? startTripLatitude,
        'start_longitude': startLongitude ?? startTripLongitude,
        'end_latitude': endLatitude ?? effectiveDestinationLatitude,
        'end_longitude': endLongitude ?? effectiveDestinationLongitude,
        'start_photo': startPhoto ?? reachedPhoto,
        'end_photo': endPhoto ?? workPhoto,
        'travel_start_time': _cleanTimestamp(travelStartTime),
        'reached_time': _cleanTimestamp(reachedTime),
        'reached_photo': reachedPhoto,
        'work_completed_time': _cleanTimestamp(workCompletedTime),
        'work_photo': workPhoto,
        if (workPhotos.isNotEmpty) 'work_photos': workPhotos,
        'return_start_time': _cleanTimestamp(returnStartTime),
        'office_reached_time': _cleanTimestamp(officeReachedTime),
        'start_trip_latitude': startTripLatitude,
        'start_trip_longitude': startTripLongitude,
        'reached_latitude': reachedLatitude,
        'reached_longitude': reachedLongitude,
        'work_end_latitude': workEndLatitude,
        'work_end_longitude': workEndLongitude,
        'return_latitude': returnLatitude,
        'return_longitude': returnLongitude,
        'office_latitude': officeLatitude,
        'office_longitude': officeLongitude,
        'travel_to_site_duration_minutes': travelToSiteDurationMinutes,
        'on_site_work_duration_minutes': onSiteWorkDurationMinutes,
        'return_travel_duration_minutes': returnTravelDurationMinutes,
        'status': status,
        if (cancellationReason != null && cancellationReason!.isNotEmpty) 'cancellation_reason': cancellationReason,
        if (cancellationPhoto != null && cancellationPhoto!.isNotEmpty) 'cancellation_photo': cancellationPhoto,
        if (cancelledAt != null && cancelledAt!.isNotEmpty) 'cancelled_at': cancelledAt,
        if (cancelledLatitude != null) 'cancelled_latitude': cancelledLatitude,
        if (cancelledLongitude != null) 'cancelled_longitude': cancelledLongitude,
        'is_paused': isPaused,
        if (pausedAt != null && pausedAt!.isNotEmpty) 'paused_at': pausedAt,
        if (pauseReason != null && pauseReason!.isNotEmpty) 'pause_reason': pauseReason,
        if (pausePhoto != null && pausePhoto!.isNotEmpty) 'pause_photo': pausePhoto,
        'total_paused_seconds': totalPausedSeconds,
        if (pauseIntervals.isNotEmpty) 'pause_intervals': pauseIntervals,
        'notes': notes,
        if (voiceNoteText != null && voiceNoteText!.isNotEmpty) 'voice_note_text': voiceNoteText,
        if (originalVoiceText != null && originalVoiceText!.isNotEmpty) 'original_voice_text': originalVoiceText,
        if (voiceLanguage != null && voiceLanguage!.isNotEmpty) 'voice_language': voiceLanguage,
        'assigned_by': assignedBy,
        'duration_minutes': durationMinutes,
        'after_completion_option': afterCompletionOption,
        'start_od_from_home': startOdFromHome,
        if (projectCode != null && projectCode!.isNotEmpty) 'project_code': projectCode,
        if (projectId != null && projectId!.isNotEmpty) 'project_id': projectId,
        'created_at': createdAt,
      };

  factory OnDutyAssignment.fromMap(Map<String, dynamic> map) {
    var rawStatus = (map['status']?.toString() ?? 'ASSIGNED').toUpperCase();
    if (rawStatus == 'ACTIVE') rawStatus = 'IN_PROGRESS';

    int parseId(dynamic val) {
      if (val is int) return val;
      if (val is num) return val.toInt();
      if (val != null) return int.tryParse(val.toString()) ?? 0;
      return 0;
    }

    var opt = map['after_completion_option']?.toString() ?? 'RETURN_TO_OFFICE';
    if (opt.contains('ASSIGN_NEXT') || opt.contains('Assign Next')) {
      opt = 'ASSIGN_NEXT_OD';
    } else if (opt.contains('Checkout') || opt.contains('CHECKOUT')) {
      opt = 'CHECKOUT_FROM_OD';
    } else {
      opt = 'RETURN_TO_OFFICE';
    }

    final destLat = (map['destination_latitude'] as num?)?.toDouble() ??
        (map['end_latitude'] as num?)?.toDouble();
    final destLng = (map['destination_longitude'] as num?)?.toDouble() ??
        (map['end_longitude'] as num?)?.toDouble();
    final destRadius = (map['destination_radius'] as num?)?.toInt() ?? 100;

    final destName = map['destination_name']?.toString() ?? '';
    final destAddress = map['destination_address']?.toString() ?? '';
    final destStr = map['destination']?.toString() ??
        map['destination_location']?.toString() ??
        map['from_location']?.toString() ??
        (destName.isNotEmpty ? destName : '');

    List<OnDutySite> parsedSites = [];
    if (map['sites'] != null && map['sites'] is List) {
      final rawSitesList = map['sites'] as List;
      parsedSites = rawSitesList
          .map((item) => OnDutySite.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    }

    // Legacy fallback: if sites list is empty but single destination info exists, create 1 site
    if (parsedSites.isEmpty && (destStr.isNotEmpty || destName.isNotEmpty || destLat != null)) {
      parsedSites = [
        OnDutySite(
          siteId: '1',
          siteName: destName.isNotEmpty ? destName : destStr,
          purpose: map['purpose']?.toString() ?? '',
          destination: destStr,
          destinationAddress: destAddress,
          latitude: destLat,
          longitude: destLng,
          radius: destRadius > 0 ? destRadius : 100,
          status: rawStatus == 'COMPLETED'
              ? 'COMPLETED'
              : (rawStatus == 'REACHED_DESTINATION'
                  ? 'REACHED'
                  : (rawStatus == 'TRAVELING_TO_DESTINATION' || rawStatus == 'IN_PROGRESS'
                      ? 'TRAVELING'
                      : 'PENDING')),
          travelStartTime: map['travel_start_time']?.toString(),
          reachedTime: map['reached_time']?.toString(),
          reachedPhoto: map['reached_photo']?.toString() ?? map['start_photo']?.toString(),
          workCompletedTime: map['work_completed_time']?.toString(),
          workPhoto: map['work_photo']?.toString() ?? map['end_photo']?.toString(),
        )
      ];
    }

    List<String> parsedWorkPhotos = [];
    if (map['work_photos'] != null && map['work_photos'] is List) {
      parsedWorkPhotos = (map['work_photos'] as List).map((x) => x.toString()).where((x) => x.isNotEmpty).toList();
    } else if (map['work_photo'] != null && map['work_photo'].toString().isNotEmpty) {
      parsedWorkPhotos = [map['work_photo'].toString()];
    }

    final topReachedPhoto = map['reached_photo']?.toString() ?? map['start_photo']?.toString();
    final topReachedTime = map['reached_time']?.toString();

    if (parsedSites.isNotEmpty) {
      for (int i = 0; i < parsedSites.length; i++) {
        final s = parsedSites[i];
        if (!s.isCompleted) {
          final isFirstSiteOrSingle = i == 0 || parsedSites.length == 1;
          final hasTopReached = isFirstSiteOrSingle &&
              ((topReachedPhoto != null && topReachedPhoto.isNotEmpty) ||
                  (topReachedTime != null && topReachedTime.isNotEmpty));

          if (rawStatus == 'REACHED_DESTINATION' ||
              (s.reachedPhoto != null && s.reachedPhoto!.isNotEmpty) ||
              (s.reachedTime != null && s.reachedTime!.isNotEmpty) ||
              hasTopReached) {
            parsedSites[i] = s.copyWith(
              status: (s.status == 'PENDING' || s.status == 'TRAVELING' || s.status == 'IN_PROGRESS')
                  ? 'REACHED'
                  : s.status,
              reachedPhoto: (s.reachedPhoto != null && s.reachedPhoto!.isNotEmpty)
                  ? s.reachedPhoto
                  : (isFirstSiteOrSingle ? topReachedPhoto : null),
              reachedTime: (s.reachedTime != null && s.reachedTime!.isNotEmpty)
                  ? s.reachedTime
                  : (isFirstSiteOrSingle ? topReachedTime : null),
            );
            if (rawStatus == 'TRAVELING_TO_DESTINATION' || rawStatus == 'IN_PROGRESS' || rawStatus == 'ASSIGNED') {
              rawStatus = 'REACHED_DESTINATION';
            }
          }
          break;
        }
      }
    }

    return OnDutyAssignment(
      id: parseId(map['id']),
      employeeId: parseId(map['employee_id']),
      employeeUuid: (map['employee_uuid'] ?? '').toString().trim(),
      employeeUid: (map['employee_uid'] ?? map['uid'])?.toString(),
      employeeCode: (map['employee_code'] ?? (map['employee_id'] is String ? map['employee_id'] : null))?.toString(),
      organizationId: (map['organization_id'] ?? map['organizationId'] ?? map['org_id'])?.toString(),
      employeeName: map['employee_name']?.toString() ?? '',
      odType: map['od_type']?.toString() ?? map['task']?.toString() ?? 'Customer Visit',
      purpose: map['purpose']?.toString() ?? map['task']?.toString() ?? '',
      destination: destStr,
      destinationName: destName.isNotEmpty ? destName : destStr,
      destinationAddress: destAddress,
      destinationLatitude: destLat,
      destinationLongitude: destLng,
      destinationRadius: destRadius > 0 ? destRadius : 100,
      sites: parsedSites,
      date: map['date']?.toString() ?? '',
      plannedStartTime: map['planned_start_time']?.toString() ?? map['assigned_time']?.toString() ?? '',
      plannedEndTime: map['planned_end_time']?.toString(),
      actualStartTime: _cleanTimestamp(map['actual_start_time']) ??
          _cleanTimestamp(map['travel_start_time']) ??
          _cleanTimestamp(map['started_time']),
      actualEndTime: _cleanTimestamp(map['actual_end_time']) ??
          _cleanTimestamp(map['office_reached_time']) ??
          _cleanTimestamp(map['completed_time']),
      startLatitude: (map['start_latitude'] as num?)?.toDouble() ?? (map['from_latitude'] as num?)?.toDouble(),
      startLongitude: (map['start_longitude'] as num?)?.toDouble() ?? (map['from_longitude'] as num?)?.toDouble(),
      endLatitude: (map['end_latitude'] as num?)?.toDouble() ?? destLat,
      endLongitude: (map['end_longitude'] as num?)?.toDouble() ?? destLng,
      startPhoto: map['start_photo']?.toString() ?? map['reached_photo']?.toString(),
      endPhoto: map['end_photo']?.toString() ?? map['work_photo']?.toString() ?? map['photo_proof_path']?.toString(),
      travelStartTime: _cleanTimestamp(map['travel_start_time']) ??
          _cleanTimestamp(map['actual_start_time']),
      reachedTime: _cleanTimestamp(map['reached_time']),
      reachedPhoto: map['reached_photo']?.toString() ?? map['start_photo']?.toString(),
      workCompletedTime: _cleanTimestamp(map['work_completed_time']),
      workPhoto: map['work_photo']?.toString() ?? map['end_photo']?.toString() ?? (parsedWorkPhotos.isNotEmpty ? parsedWorkPhotos.first : null),
      workPhotos: parsedWorkPhotos,
      returnStartTime: _cleanTimestamp(map['return_start_time']),
      officeReachedTime: _cleanTimestamp(map['office_reached_time']) ??
          _cleanTimestamp(map['actual_end_time']),
      startTripLatitude: (map['start_trip_latitude'] as num?)?.toDouble() ?? (map['start_latitude'] as num?)?.toDouble(),
      startTripLongitude: (map['start_trip_longitude'] as num?)?.toDouble() ?? (map['start_longitude'] as num?)?.toDouble(),
      reachedLatitude: (map['reached_latitude'] as num?)?.toDouble(),
      reachedLongitude: (map['reached_longitude'] as num?)?.toDouble(),
      workEndLatitude: (map['work_end_latitude'] as num?)?.toDouble(),
      workEndLongitude: (map['work_end_longitude'] as num?)?.toDouble(),
      returnLatitude: (map['return_latitude'] as num?)?.toDouble(),
      returnLongitude: (map['return_longitude'] as num?)?.toDouble(),
      officeLatitude: (map['office_latitude'] as num?)?.toDouble(),
      officeLongitude: (map['office_longitude'] as num?)?.toDouble(),
      travelToSiteDurationMinutes: parseId(map['travel_to_site_duration_minutes']),
      onSiteWorkDurationMinutes: parseId(map['on_site_work_duration_minutes']),
      returnTravelDurationMinutes: parseId(map['return_travel_duration_minutes']),
      status: rawStatus,
      cancellationReason: map['cancellation_reason']?.toString(),
      cancellationPhoto: map['cancellation_photo']?.toString(),
      cancelledAt: map['cancelled_at']?.toString(),
      cancelledLatitude: (map['cancelled_latitude'] as num?)?.toDouble(),
      cancelledLongitude: (map['cancelled_longitude'] as num?)?.toDouble(),
      isPaused: map['is_paused'] == true,
      pausedAt: map['paused_at']?.toString(),
      pauseReason: map['pause_reason']?.toString(),
      pausePhoto: map['pause_photo']?.toString(),
      totalPausedSeconds: parseId(map['total_paused_seconds']),
      pauseIntervals: (map['pause_intervals'] is List)
          ? (map['pause_intervals'] as List)
              .whereType<Map>()
              .map((it) => Map<String, dynamic>.from(it))
              .toList()
          : const [],
      notes: map['notes']?.toString() ?? map['instructions']?.toString() ?? '',
      voiceNoteText: map['voice_note_text']?.toString(),
      originalVoiceText: map['original_voice_text']?.toString(),
      voiceLanguage: map['voice_language']?.toString(),
      assignedBy: map['assigned_by']?.toString() ?? 'Admin',
      durationMinutes: parseId(map['duration_minutes']),
      afterCompletionOption: opt,
      startOdFromHome: map['start_od_from_home'] == true || map['start_from_home'] == true,
      projectCode: (map['project_code'] ?? map['projectCode'])?.toString(),
      projectId: (map['project_id'] ?? map['projectId'])?.toString(),
      createdAt: map['created_at']?.toString() ?? map['createdAt']?.toString() ?? '',
    );
  }

  OnDutyAssignment copyWith({
    int? id,
    int? employeeId,
    String? employeeUuid,
    String? employeeUid,
    String? employeeCode,
    String? organizationId,
    String? employeeName,
    String? odType,
    String? purpose,
    String? destination,
    String? destinationName,
    String? destinationAddress,
    double? destinationLatitude,
    double? destinationLongitude,
    int? destinationRadius,
    List<OnDutySite>? sites,
    String? date,
    String? plannedStartTime,
    String? plannedEndTime,
    String? actualStartTime,
    String? actualEndTime,
    double? startLatitude,
    double? startLongitude,
    double? endLatitude,
    double? endLongitude,
    String? startPhoto,
    String? endPhoto,
    String? travelStartTime,
    String? reachedTime,
    String? reachedPhoto,
    String? workCompletedTime,
    String? workPhoto,
    List<String>? workPhotos,
    String? returnStartTime,
    String? officeReachedTime,
    double? startTripLatitude,
    double? startTripLongitude,
    double? reachedLatitude,
    double? reachedLongitude,
    double? workEndLatitude,
    double? workEndLongitude,
    double? returnLatitude,
    double? returnLongitude,
    double? officeLatitude,
    double? officeLongitude,
    int? travelToSiteDurationMinutes,
    int? onSiteWorkDurationMinutes,
    int? returnTravelDurationMinutes,
    String? status,
    String? cancellationReason,
    String? cancellationPhoto,
    String? cancelledAt,
    double? cancelledLatitude,
    double? cancelledLongitude,
    bool? isPaused,
    String? pausedAt,
    String? pauseReason,
    String? pausePhoto,
    int? totalPausedSeconds,
    List<Map<String, dynamic>>? pauseIntervals,
    String? notes,
    String? voiceNoteText,
    String? originalVoiceText,
    String? voiceLanguage,
    String? assignedBy,
    int? durationMinutes,
    String? afterCompletionOption,
    bool? startOdFromHome,
    String? projectCode,
    String? projectId,
    String? createdAt,
  }) {
    return OnDutyAssignment(
      id: id ?? this.id,
      employeeId: employeeId ?? this.employeeId,
      employeeUuid: employeeUuid ?? this.employeeUuid,
      employeeUid: employeeUid ?? this.employeeUid,
      employeeCode: employeeCode ?? this.employeeCode,
      organizationId: organizationId ?? this.organizationId,
      employeeName: employeeName ?? this.employeeName,
      projectCode: projectCode ?? this.projectCode,
      projectId: projectId ?? this.projectId,
      odType: odType ?? this.odType,
      purpose: purpose ?? this.purpose,
      destination: destination ?? this.destination,
      destinationName: destinationName ?? this.destinationName,
      destinationAddress: destinationAddress ?? this.destinationAddress,
      destinationLatitude: destinationLatitude ?? this.destinationLatitude,
      destinationLongitude: destinationLongitude ?? this.destinationLongitude,
      destinationRadius: destinationRadius ?? this.destinationRadius,
      sites: sites ?? this.sites,
      date: date ?? this.date,
      plannedStartTime: plannedStartTime ?? this.plannedStartTime,
      plannedEndTime: plannedEndTime ?? this.plannedEndTime,
      actualStartTime: actualStartTime ?? this.actualStartTime,
      actualEndTime: actualEndTime ?? this.actualEndTime,
      startLatitude: startLatitude ?? this.startLatitude,
      startLongitude: startLongitude ?? this.startLongitude,
      endLatitude: endLatitude ?? this.endLatitude,
      endLongitude: endLongitude ?? this.endLongitude,
      startPhoto: startPhoto ?? this.startPhoto,
      endPhoto: endPhoto ?? this.endPhoto,
      travelStartTime: travelStartTime ?? this.travelStartTime,
      reachedTime: reachedTime ?? this.reachedTime,
      reachedPhoto: reachedPhoto ?? this.reachedPhoto,
      workCompletedTime: workCompletedTime ?? this.workCompletedTime,
      workPhoto: workPhoto ?? this.workPhoto,
      workPhotos: workPhotos ?? this.workPhotos,
      returnStartTime: returnStartTime ?? this.returnStartTime,
      officeReachedTime: officeReachedTime ?? this.officeReachedTime,
      startTripLatitude: startTripLatitude ?? this.startTripLatitude,
      startTripLongitude: startTripLongitude ?? this.startTripLongitude,
      reachedLatitude: reachedLatitude ?? this.reachedLatitude,
      reachedLongitude: reachedLongitude ?? this.reachedLongitude,
      workEndLatitude: workEndLatitude ?? this.workEndLatitude,
      workEndLongitude: workEndLongitude ?? this.workEndLongitude,
      returnLatitude: returnLatitude ?? this.returnLatitude,
      returnLongitude: returnLongitude ?? this.returnLongitude,
      officeLatitude: officeLatitude ?? this.officeLatitude,
      officeLongitude: officeLongitude ?? this.officeLongitude,
      travelToSiteDurationMinutes: travelToSiteDurationMinutes ?? this.travelToSiteDurationMinutes,
      onSiteWorkDurationMinutes: onSiteWorkDurationMinutes ?? this.onSiteWorkDurationMinutes,
      returnTravelDurationMinutes: returnTravelDurationMinutes ?? this.returnTravelDurationMinutes,
      status: status ?? this.status,
      cancellationReason: cancellationReason ?? this.cancellationReason,
      cancellationPhoto: cancellationPhoto ?? this.cancellationPhoto,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      cancelledLatitude: cancelledLatitude ?? this.cancelledLatitude,
      cancelledLongitude: cancelledLongitude ?? this.cancelledLongitude,
      isPaused: isPaused ?? this.isPaused,
      pausedAt: pausedAt ?? this.pausedAt,
      pauseReason: pauseReason ?? this.pauseReason,
      pausePhoto: pausePhoto ?? this.pausePhoto,
      totalPausedSeconds: totalPausedSeconds ?? this.totalPausedSeconds,
      pauseIntervals: pauseIntervals ?? this.pauseIntervals,
      notes: notes ?? this.notes,
      voiceNoteText: voiceNoteText ?? this.voiceNoteText,
      originalVoiceText: originalVoiceText ?? this.originalVoiceText,
      voiceLanguage: voiceLanguage ?? this.voiceLanguage,
      assignedBy: assignedBy ?? this.assignedBy,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      afterCompletionOption: afterCompletionOption ?? this.afterCompletionOption,
      startOdFromHome: startOdFromHome ?? this.startOdFromHome,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
