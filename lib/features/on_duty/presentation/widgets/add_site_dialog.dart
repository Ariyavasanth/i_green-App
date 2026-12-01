import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../employee/providers/employee_providers.dart';
import '../../domain/on_duty_site.dart';
import '../../domain/saved_location.dart';
import '../../providers/saved_location_providers.dart';
import 'destination_map_picker.dart';

class AddSiteDialog extends ConsumerStatefulWidget {
  const AddSiteDialog({
    super.key,
    this.siteNumber = 1,
    this.existingSite,
  });

  final int siteNumber;
  final OnDutySite? existingSite;

  @override
  ConsumerState<AddSiteDialog> createState() => _AddSiteDialogState();
}

class _AddSiteDialogState extends ConsumerState<AddSiteDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _siteNameController;
  late final TextEditingController _notesController;

  SelectedDestination? _destination;
  int _selectedRadius = 200;

  static const _radiusOptions = [200, 500, 1000];

  @override
  void initState() {
    super.initState();
    final existing = widget.existingSite;
    _siteNameController = TextEditingController(text: existing?.siteName ?? '');
    _notesController = TextEditingController(text: existing?.notes ?? '');

    if (existing != null) {
      _selectedRadius = existing.radius > 0 ? existing.radius : 200;
      if (existing.latitude != null && existing.longitude != null) {
        _destination = SelectedDestination(
          name: existing.destinationName.isNotEmpty ? existing.destinationName : existing.destination,
          address: existing.destinationAddress,
          latitude: existing.latitude!,
          longitude: existing.longitude!,
          radius: _selectedRadius,
        );
      }
    }
  }

  @override
  void dispose() {
    _siteNameController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDestinationOnMap() async {
    final result = await Navigator.of(context).push<SelectedDestination>(
      MaterialPageRoute(
        builder: (ctx) => DestinationMapPickerScreen(
          initialDestination: _destination,
        ),
      ),
    );

    if (result != null) {
      setState(() {
        _destination = result;
        _selectedRadius = result.radius;
        if (_siteNameController.text.trim().isEmpty && result.name.isNotEmpty) {
          _siteNameController.text = result.name;
        }
      });
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    if (_destination == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please search and select a site location on the map'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final siteName = _siteNameController.text.trim();
    final empId = ref.read(currentEmployeeProvider)?.id ?? 0;
    if (empId > 0) {
      ref.read(savedLocationRepositoryProvider).upsertLocation(
            SavedLocation(
              id: '',
              employeeId: empId,
              label: '',
              placeName: _destination!.name.isNotEmpty ? _destination!.name : siteName,
              address: _destination!.address,
              latitude: _destination!.latitude,
              longitude: _destination!.longitude,
              radius: _selectedRadius,
              isFavorite: false,
              lastUsedAt: DateTime.now(),
            ),
          );
    }
    final site = OnDutySite(
      siteId: widget.existingSite?.siteId ?? DateTime.now().millisecondsSinceEpoch.toString(),
      siteName: siteName,
      purpose: widget.existingSite?.purpose ?? '',
      destination: _destination!.name.isNotEmpty ? _destination!.name : siteName,
      destinationAddress: _destination!.address,
      latitude: _destination!.latitude,
      longitude: _destination!.longitude,
      radius: _selectedRadius,
      status: widget.existingSite?.status ?? 'PENDING',
      notes: _notesController.text.trim(),
    );

    Navigator.of(context).pop(site);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primaryColor = const Color(0xFF9CC70A);
    final darkAccent = const Color(0xFF414A51);
    final empId = ref.watch(currentEmployeeProvider)?.id ?? 0;
    final savedLocations = empId > 0
        ? (ref.watch(savedLocationsProvider(empId)).valueOrNull ?? const <SavedLocation>[])
        : const <SavedLocation>[];

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: primaryColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.add_location_alt_rounded, color: darkAccent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.existingSite != null ? 'Edit Site ${widget.siteNumber}' : 'Add Site ${widget.siteNumber}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: darkAccent,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Site Name Input
                Text(
                  'Site Name / Destination *',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _siteNameController,
                  decoration: InputDecoration(
                    hintText: 'e.g. Tambaram Site / Client Office',
                    prefixIcon: const Icon(Icons.business_rounded, size: 20),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter site name' : null,
                ),
                const SizedBox(height: 14),

                if (savedLocations.isNotEmpty) ...[
                  Text(
                    'Saved & Recent Places',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: savedLocations.take(10).map((loc) {
                        final isSelected = _destination != null &&
                            (_destination!.latitude - loc.latitude).abs() < 0.0005 &&
                            (_destination!.longitude - loc.longitude).abs() < 0.0005;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ActionChip(
                            avatar: Icon(
                              loc.isFavorite ? Icons.star_rounded : Icons.history_rounded,
                              size: 16,
                              color: loc.isFavorite ? primaryColor : Colors.grey.shade600,
                            ),
                            label: Text(
                              loc.displayTitle,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                color: darkAccent,
                              ),
                            ),
                            backgroundColor: isSelected ? primaryColor.withOpacity(0.18) : const Color(0xFFF8FAFC),
                            side: BorderSide(
                              color: isSelected ? primaryColor : Colors.grey.shade300,
                            ),
                            onPressed: () {
                              setState(() {
                                _destination = SelectedDestination(
                                  name: loc.placeName.isNotEmpty ? loc.placeName : loc.displayTitle,
                                  address: loc.address,
                                  latitude: loc.latitude,
                                  longitude: loc.longitude,
                                  radius: loc.radius > 0 ? loc.radius : 200,
                                );
                                _selectedRadius = loc.radius > 0 ? loc.radius : 200;
                                _siteNameController.text = loc.displayTitle;
                              });
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Location Map Selection Card
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Location & Geofence *',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: Colors.grey.shade800,
                      ),
                    ),
                    if (_destination != null && empId > 0)
                      Builder(
                        builder: (context) {
                          final matched = savedLocations.where(
                            (s) =>
                                (s.latitude - _destination!.latitude).abs() < 0.0005 &&
                                (s.longitude - _destination!.longitude).abs() < 0.0005,
                          ).firstOrNull;
                          final isFav = matched?.isFavorite == true;
                          return InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () async {
                              final repo = ref.read(savedLocationRepositoryProvider);
                              if (isFav && matched != null) {
                                await repo.toggleFavorite(matched.id, false);
                              } else {
                                final customLabel = _siteNameController.text.trim().isNotEmpty
                                    ? _siteNameController.text.trim()
                                    : (_destination!.name.isNotEmpty ? _destination!.name : 'Saved Site');
                                if (matched != null && matched.id.isNotEmpty) {
                                  await repo.toggleFavorite(matched.id, true, label: customLabel);
                                } else {
                                  await repo.upsertLocation(
                                    SavedLocation(
                                      id: '',
                                      employeeId: empId,
                                      label: customLabel,
                                      placeName: _destination!.name.isNotEmpty ? _destination!.name : customLabel,
                                      address: _destination!.address,
                                      latitude: _destination!.latitude,
                                      longitude: _destination!.longitude,
                                      radius: _selectedRadius,
                                      isFavorite: true,
                                      lastUsedAt: DateTime.now(),
                                    ),
                                  );
                                }
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isFav ? Icons.star_rounded : Icons.star_border_rounded,
                                    size: 18,
                                    color: isFav ? primaryColor : Colors.grey.shade600,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isFav ? 'Favorited' : 'Save Fav',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isFav ? darkAccent : Colors.grey.shade700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                InkWell(
                  onTap: _pickDestinationOnMap,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _destination != null ? primaryColor.withOpacity(0.08) : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _destination != null ? primaryColor : Colors.grey.shade300,
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.map_outlined,
                          color: _destination != null ? darkAccent : Colors.grey.shade600,
                          size: 28,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _destination != null
                                    ? (_destination!.name.isNotEmpty ? _destination!.name : 'Selected Location')
                                    : 'Search & Pick Location on Map',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: _destination != null ? darkAccent : Colors.grey.shade700,
                                ),
                              ),
                              if (_destination != null && _destination!.address.isNotEmpty)
                                Text(
                                  _destination!.address,
                                  style: theme.textTheme.bodySmall?.copyWith(color: Colors.grey.shade600),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              if (_destination != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Lat: ${_destination!.latitude.toStringAsFixed(4)}, Lng: ${_destination!.longitude.toStringAsFixed(4)}',
                                    style: TextStyle(fontSize: 11, color: primaryColor.withValues(alpha: 0.9), fontWeight: FontWeight.bold),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Icon(
                          _destination != null ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
                          color: _destination != null ? primaryColor : Colors.grey.shade500,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Geofence Radius Selection
                Text(
                  'Allowed Geofence Radius',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _radiusOptions.map((r) {
                    final selected = _selectedRadius == r;
                    return ChoiceChip(
                      label: Text(r >= 1000 ? '${r ~/ 1000} km' : '${r}m'),
                      selected: selected,
                      selectedColor: primaryColor,
                      backgroundColor: Colors.grey.shade200,
                      labelStyle: TextStyle(
                        color: selected ? Colors.black : Colors.grey.shade800,
                        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (val) {
                        if (val) {
                          setState(() {
                            _selectedRadius = r;
                            if (_destination != null) {
                              _destination = SelectedDestination(
                                name: _destination!.name,
                                address: _destination!.address,
                                latitude: _destination!.latitude,
                                longitude: _destination!.longitude,
                                radius: r,
                              );
                            }
                          });
                        }
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),

                // Additional Notes
                Text(
                  'Notes / Remarks (Optional)',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _notesController,
                  maxLines: 2,
                  decoration: InputDecoration(
                    hintText: 'Add instructions or reference info',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 20),

                // Action Buttons
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _submit,
                      icon: const Icon(Icons.check, size: 18, color: Colors.black),
                      label: Text(
                        widget.existingSite != null ? 'Update Site' : 'Save Site',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.black),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
