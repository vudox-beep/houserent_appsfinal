import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../services/api_service.dart';
import '../../utils/app_error.dart';
import '../../widgets/skeleton_loader.dart';
import 'dealer_add_property_screen.dart';

class DealerPropertiesScreen extends StatefulWidget {
  const DealerPropertiesScreen({super.key});

  @override
  State<DealerPropertiesScreen> createState() => _DealerPropertiesScreenState();
}

class _DealerPropertiesScreenState extends State<DealerPropertiesScreen> {
  List<dynamic> _properties = [];
  bool _isLoading = true;
  String _filter = 'all'; // 'all', 'available', 'taken'

  String? _propertyIdOf(dynamic property) {
    if (property is! Map) return null;
    final map = Map<String, dynamic>.from(property);
    final id = map['id'] ?? map['property_id'] ?? map['propertyId'];
    final parsed = id?.toString().trim();
    if (parsed == null || parsed.isEmpty) return null;
    return parsed;
  }

  @override
  void initState() {
    super.initState();
    _loadProperties();
  }

  Future<void> _loadProperties() async {
    try {
      final response = await ApiService.fetchDealerProperties();
      if (mounted) {
        setState(() {
          // fetchDealerProperties returns {'status': 'success', 'data': [...]}
          // However, the backend might return the JSON array directly and ApiService puts it in 'data'.
          if (response['status'] == 'success') {
            final data = response['data'];
            if (data is List) {
              _properties = data;
            } else if (data is Map && data['properties'] != null) {
              _properties = data['properties'];
            } else if (data is Map && data['data'] != null) {
              _properties = data['data'];
            } else {
              _properties = [];
            }
          } else {
            _properties = [];
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppError.userMessage(e, fallback: 'Failed to load properties.'),
            ),
          ),
        );
      }
    }
  }

  String? _resolvePropertyImage(dynamic property) {
    if (property is! Map) return null;
    if (property['main_image'] != null &&
        property['main_image'].toString().trim().isNotEmpty) {
      return property['main_image'].toString().trim().replaceAll('`', '');
    }
    if (property['images'] is List && (property['images'] as List).isNotEmpty) {
      final firstImage = property['images'][0];
      if (firstImage is Map && firstImage['url'] != null) {
        return firstImage['url'].toString().trim().replaceAll('`', '');
      }
      if (firstImage is String) {
        var path = firstImage.trim().replaceAll('`', '');
        if (path.startsWith('http')) return path;
        if (path.startsWith('/')) path = path.substring(1);
        if (path.startsWith('assets/')) return 'https://houseforrent.site/$path';
        if (path.startsWith('uploads/')) {
          return 'https://houseforrent.site/php_backend/api/$path';
        }
        return 'https://houseforrent.site/assets/$path';
      }
    }
    return null;
  }

  List<dynamic> get _filteredProperties {
    if (_filter == 'all') return _properties;
    return _properties.where((p) {
      final st = (p['status'] ?? 'available').toString().toLowerCase();
      final isTaken = ['taken', 'rented', 'sold', 'inactive'].contains(st);
      return _filter == 'taken' ? isTaken : !isTaken;
    }).toList();
  }

  Widget _filterChip(String key, String label, int count, bool isDark) {
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final selected = _filter == key;
    final activeBg = isDark ? brandGold : brandBrown;
    final activeFg = isDark ? Colors.black87 : Colors.white;
    return GestureDetector(
      onTap: () => setState(() => _filter = key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? activeBg
              : (isDark ? const Color(0xFF1E1B18) : Colors.white),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected
                ? activeBg
                : (isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.08)),
          ),
        ),
        child: Text(
          '$label ($count)',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected
                ? activeFg
                : (isDark ? Colors.white70 : Colors.black87),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final cardSurface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final muted = isDark ? Colors.white60 : const Color(0xFF6B6560);

    final availableCount = _properties.where((p) {
      final st = (p['status'] ?? 'available').toString().toLowerCase();
      return !['taken', 'rented', 'sold', 'inactive'].contains(st);
    }).length;
    final takenCount = _properties.length - availableCount;
    final filtered = _filteredProperties;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Modern Header + Filter Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'My Properties',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1F1A17),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_properties.length} total listing${_properties.length == 1 ? '' : 's'}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      final updated = await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) =>
                              const DealerAddPropertyScreen(),
                        ),
                      );
                      if (updated == true && mounted) {
                        _loadProperties();
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 19),
                    label: const Text(
                      'Add New',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: brandGold,
                      foregroundColor: Colors.black87,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _filterChip('all', 'All', _properties.length, isDark),
                    const SizedBox(width: 8),
                    _filterChip('available', 'Available', availableCount, isDark),
                    const SizedBox(width: 8),
                    _filterChip('taken', 'Taken', takenCount, isDark),
                  ],
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: _isLoading
              ? const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: SkeletonDealerProperties(),
                )
              : filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: brandBrown.withValues(alpha: 0.10),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.home_work_outlined,
                                size: 38,
                                color: isDark ? brandGold : brandBrown,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              _properties.isEmpty
                                  ? 'No properties yet'
                                  : 'No listings match this filter',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _properties.isEmpty
                                  ? 'Tap "Add New" to publish your first house or apartment.'
                                  : 'Switch to All to see all of your properties.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: muted),
                            ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      color: brandBrown,
                      onRefresh: _loadProperties,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final property = filtered[index];
                          final title =
                              (property['title'] ?? 'Untitled Property')
                                  .toString();
                          final location =
                              (property['location'] ?? 'Location not set')
                                  .toString();
                          final type =
                              (property['property_type'] ??
                                      property['type'] ??
                                      'House')
                                  .toString();
                          final currency =
                              (property['currency'] ?? 'ZMW').toString();
                          final price = (property['price'] ?? '0').toString();
                          final views = property['views'] ?? 0;
                          final rawStatus =
                              (property['status'] ?? 'available').toString();
                          final isTaken = [
                            'taken',
                            'rented',
                            'sold',
                            'inactive',
                          ].contains(rawStatus.toLowerCase());
                          final imageUrl = _resolvePropertyImage(property);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: cardSurface,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: borderColor),
                              boxShadow: isDark
                                  ? null
                                  : [
                                      BoxShadow(
                                        color: Colors.black
                                            .withValues(alpha: 0.035),
                                        blurRadius: 12,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                            ),
                            child: Column(
                              children: [
                                InkWell(
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(18),
                                  ),
                                  onTap: () => _viewProperty(property),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // Thumbnail
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: Container(
                                            width: 84,
                                            height: 84,
                                            color: isDark
                                                ? Colors.white
                                                    .withValues(alpha: 0.06)
                                                : const Color(0xFFF3EFEA),
                                            child: imageUrl != null
                                                ? Image.network(
                                                    imageUrl,
                                                    fit: BoxFit.cover,
                                                    errorBuilder: (_, __, ___) =>
                                                        Icon(
                                                      Icons.home_work_outlined,
                                                      color: muted,
                                                      size: 28,
                                                    ),
                                                  )
                                                : Icon(
                                                    Icons.home_work_outlined,
                                                    color: muted,
                                                    size: 28,
                                                  ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        // Details
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        fontSize: 15,
                                                        color: isDark
                                                            ? Colors.white
                                                            : const Color(
                                                                0xFF1F1A17,
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: isTaken
                                                          ? Colors.orange
                                                              .withValues(
                                                                alpha: 0.14,
                                                              )
                                                          : Colors.green
                                                              .withValues(
                                                                alpha: 0.14,
                                                              ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            99,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      rawStatus.toUpperCase(),
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: isTaken
                                                            ? Colors.orange
                                                                .shade800
                                                            : Colors.green
                                                                .shade700,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Row(
                                                children: [
                                                  Icon(
                                                    Icons.location_on_outlined,
                                                    size: 13.5,
                                                    color: muted,
                                                  ),
                                                  const SizedBox(width: 3),
                                                  Expanded(
                                                    child: Text(
                                                      location,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 12.5,
                                                        color: muted,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 8),
                                              Row(
                                                children: [
                                                  Text(
                                                    '$currency $price',
                                                    style: TextStyle(
                                                      fontSize: 15.5,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                      color: isDark
                                                          ? brandGold
                                                          : brandBrown,
                                                    ),
                                                  ),
                                                  const Spacer(),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: isDark
                                                          ? Colors.white
                                                              .withValues(
                                                                alpha: 0.06,
                                                              )
                                                          : const Color(
                                                              0xFFF5F2EE,
                                                            ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            99,
                                                          ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .visibility_outlined,
                                                          size: 13,
                                                          color: muted,
                                                        ),
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Text(
                                                          '$views',
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: muted,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Divider(height: 1, color: borderColor),
                                // Clean Bottom Action Strip
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: brandBrown.withValues(
                                            alpha: 0.08,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          type,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: isDark
                                                ? brandGold
                                                : brandBrown,
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      _buildActionButton(
                                        Icons.visibility_outlined,
                                        () => _viewProperty(property),
                                      ),
                                      const SizedBox(width: 6),
                                      _buildActionButton(
                                        Icons.edit_outlined,
                                        () => _editProperty(property),
                                      ),
                                      const SizedBox(width: 6),
                                      _buildStatusToggleAction(property),
                                      const SizedBox(width: 6),
                                      _buildActionButton(
                                        Icons.delete_outline_rounded,
                                        () => _confirmDeleteProperty(property),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildActionButton(IconData icon, VoidCallback onPressed) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: IconButton(
        icon: Icon(icon, color: colors.onSurfaceVariant, size: 16),
        onPressed: onPressed,
        padding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(),
      ),
    );
  }

  Widget _buildStatusToggleAction(dynamic property) {
    final status = (property['status'] ?? 'available').toString().toLowerCase();
    final isTaken = ['taken', 'rented', 'sold'].contains(status);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: isTaken ? Colors.green.shade300 : Colors.orange.shade300,
        ),
        borderRadius: BorderRadius.circular(8),
        color: (isTaken ? Colors.green : Colors.orange).withValues(alpha: 0.16),
      ),
      child: IconButton(
        icon: Icon(
          isTaken ? Icons.check_circle : Icons.check_circle_outline,
          color: isTaken ? Colors.green.shade700 : Colors.orange.shade700,
          size: 16,
        ),
        tooltip: isTaken ? 'Mark as Available' : 'Mark as Taken',
        onPressed: () => _togglePropertyStatus(property),
        padding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(),
      ),
    );
  }

  Future<void> _togglePropertyStatus(dynamic property) async {
    final propertyId = _propertyIdOf(property);
    if (propertyId == null) return;

    final currentStatus = (property['status'] ?? 'available')
        .toString()
        .toLowerCase();
    final newStatus = ['taken', 'rented', 'sold'].contains(currentStatus)
        ? 'available'
        : 'taken';

    try {
      final response = await ApiService.updatePropertyStatus(
        propertyId,
        newStatus,
      );
      if (response['status'] == 'success') {
        _loadProperties(); // Reload properties to show updated status
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Property marked as $newStatus')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(response['message'] ?? 'Failed to update status'),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error updating status')));
    }
  }

  Future<void> _editProperty(dynamic property) async {
    final propertyMap = Map<String, dynamic>.from(property);
    propertyMap['id'] = _propertyIdOf(property);
    final updated = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            DealerAddPropertyScreen(propertyToEdit: propertyMap),
      ),
    );

    if (updated == true && mounted) {
      _loadProperties();
    }
  }

  void _viewProperty(dynamic property) {
    final propertyId = _propertyIdOf(property);
    if (propertyId == null || propertyId.isEmpty) return;
    context.push('/property/$propertyId');
  }

  Future<void> _confirmDeleteProperty(dynamic property) async {
    final propertyId = _propertyIdOf(property);
    if (propertyId == null || propertyId.isEmpty) return;

    final title = property['title']?.toString() ?? 'this property';
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Property'),
          content: Text(
            'Are you sure you want to delete "$title"? This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade600,
                foregroundColor: Colors.white,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true) return;

    try {
      final response = await ApiService.deleteProperty(propertyId);
      if (response['status'] == 'success') {
        if (!mounted) return;
        _loadProperties();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Property deleted successfully')),
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(response['message'] ?? 'Failed to delete property'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: 'Failed to delete property.'),
          ),
        ),
      );
    }
  }
}
