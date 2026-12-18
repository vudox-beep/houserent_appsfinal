import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../services/api_service.dart';
import '../../utils/app_error.dart';

class DealerImageUploadScreen extends StatefulWidget {
  final Map<String, dynamic> propertyData;
  final String? propertyId;
  final bool isEditing;

  const DealerImageUploadScreen({
    super.key,
    required this.propertyData,
    this.propertyId,
    this.isEditing = false,
  });

  @override
  State<DealerImageUploadScreen> createState() =>
      _DealerImageUploadScreenState();
}

class _DealerImageUploadScreenState extends State<DealerImageUploadScreen> {
  final List<XFile> _selectedFiles = [];
  final List<Map<String, dynamic>> _existingImages = [];
  final Set<String> _removedImageIds = {};
  bool _isUploading = false;
  bool _isLoadingExisting = false;
  bool _isLoadingPlan = false;
  bool _isProUser = false;
  String _uploadStatusText = 'Uploading property and media...';
  final ImagePicker _picker = ImagePicker();
  static const int _freeMaxImages = 9;
  static const int _proMaxImages = 15;

  int get _maxImagesForPlan => _isProUser ? _proMaxImages : _freeMaxImages;

  @override
  void initState() {
    super.initState();
    _loadPlanStatus();
    if (widget.isEditing && (widget.propertyId?.isNotEmpty ?? false)) {
      _loadExistingImages();
    }
  }

  Future<void> _loadPlanStatus() async {
    setState(() {
      _isLoadingPlan = true;
    });
    try {
      final subscription = await ApiService.fetchDealerSubscription();
      final profile = await ApiService.getProfile();
      if (!mounted) return;
      setState(() {
        _isProUser = _resolveIsPro(subscription, profile);
      });
    } catch (_) {
      // Default stays free for safety.
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingPlan = false;
        });
      }
    }
  }

  bool _resolveIsPro(
    Map<String, dynamic>? subscription,
    Map<String, dynamic>? profile,
  ) {
    String lower(dynamic v) => (v ?? '').toString().trim().toLowerCase();
    final subStatus = lower(subscription?['subscription_status']);
    final planName = lower(subscription?['plan_name']);
    final paidType = lower(profile?['paid_type'] ?? subscription?['paid_type']);
    final accountType = lower(
      profile?['account_type'] ?? subscription?['account_type'],
    );

    final isExplicitFree =
        planName.contains('free') ||
        planName.contains('trial') ||
        accountType.contains('free') ||
        paidType.contains('free');
    final isProToken =
        planName.contains('pro') ||
        accountType.contains('pro') ||
        paidType.contains('pro') ||
        paidType.contains('paid');
    final isActive = subStatus == 'active';

    if (isExplicitFree && !isProToken) return false;
    return isProToken || isActive;
  }

  bool _isVideoFilePath(String path) {
    final p = path.toLowerCase();
    return p.endsWith('.mp4') ||
        p.endsWith('.mov') ||
        p.endsWith('.m4v') ||
        p.endsWith('.avi');
  }

  int _existingImageCountAfterRemovals() {
    return _existingImages.where((img) {
      final id = (img['id'] ?? '').toString();
      if (id.isEmpty) return true;
      return !_removedImageIds.contains(id);
    }).length;
  }

  int _newSelectedImageCount() {
    return _selectedFiles.where((f) => !_isVideoFilePath(f.path)).length;
  }

  Future<void> _loadExistingImages() async {
    final propertyId = widget.propertyId;
    if (propertyId == null || propertyId.isEmpty) return;

    setState(() {
      _isLoadingExisting = true;
    });
    try {
      final details = await ApiService.fetchPropertyDetails(propertyId);
      final rawImages = details['images'];
      if (rawImages is List) {
        final parsed = <Map<String, dynamic>>[];
        for (final img in rawImages) {
          if (img is Map) {
            final map = Map<String, dynamic>.from(img);
            final imageId = (map['id'] ?? '').toString();
            final url = (map['url'] ?? map['image_path'] ?? '')
                .toString()
                .trim();
            if (imageId.isNotEmpty && url.isNotEmpty) {
              parsed.add({
                'id': imageId,
                'url': url,
                'is_main': map['is_main']?.toString() == '1',
              });
            }
          } else if (img is String && img.trim().isNotEmpty) {
            parsed.add({'id': '', 'url': img.trim(), 'is_main': false});
          }
        }
        if (mounted) {
          setState(() {
            _existingImages
              ..clear()
              ..addAll(parsed);
          });
        }
      }
    } catch (_) {
      // Keep edit flow usable even if existing image fetch fails.
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingExisting = false;
        });
      }
    }
  }

  void _removeExistingImage(Map<String, dynamic> image) {
    final id = (image['id'] ?? '').toString();
    if (id.isNotEmpty) {
      _removedImageIds.add(id);
    }
    setState(() {
      _existingImages.removeWhere(
        (e) => (e['id'] ?? '').toString() == id && id.isNotEmpty,
      );
      if (id.isEmpty) {
        _existingImages.remove(image);
      }
    });
  }

  Future<void> _pickFiles() async {
    try {
      // Pick multiple images and optionally a video
      final List<XFile> pickedImages = await _picker.pickMultiImage();
      if (pickedImages.isNotEmpty) {
        final maxAllowed = _maxImagesForPlan;
        final currentImages =
            _existingImageCountAfterRemovals() + _newSelectedImageCount();
        final allowedRemaining = maxAllowed - currentImages;
        if (allowedRemaining <= 0) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  _isProUser
                      ? 'Paid landlords can upload up to $_proMaxImages images per property.'
                      : 'Upgrade to Pro to upload up to $_proMaxImages images. Free accounts can use up to $_freeMaxImages images.',
                ),
              ),
            );
          }
          return;
        }

        final capped = pickedImages.take(allowedRemaining).toList();
        setState(() {
          _selectedFiles.addAll(capped);
        });

        if (pickedImages.length > capped.length && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                _isProUser
                    ? 'Maximum of $_proMaxImages images per property reached.'
                    : 'Upgrade to Pro to upload up to $_proMaxImages images.',
              ),
            ),
          );
        }
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: 'Unable to pick files.'),
          ),
        ),
      );
    }
  }

  Future<void> _pickVideo() async {
    if (!_isProUser) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Video upload is available on Pro only. Please upgrade to Pro.',
          ),
        ),
      );
      return;
    }
    try {
      final XFile? video = await _picker.pickVideo(source: ImageSource.gallery);
      if (video != null) {
        setState(() {
          _selectedFiles.add(video);
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: 'Unable to pick video.'),
          ),
        ),
      );
    }
  }

  void _removeFile(int index) {
    setState(() {
      _selectedFiles.removeAt(index);
    });
  }

  Future<void> _submitProperty() async {
    if (!widget.isEditing && _selectedFiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least one image.')),
      );
      return;
    }

    setState(() {
      _isUploading = true;
      _uploadStatusText = 'Saving property details...';
    });

    try {
      if (widget.isEditing) {
        final propertyId = widget.propertyId;
        if (propertyId == null || propertyId.isEmpty) {
          throw Exception('Missing property ID for update');
        }

        final totalImagesAfter =
            _existingImageCountAfterRemovals() + _newSelectedImageCount();
        if (totalImagesAfter > _maxImagesForPlan) {
          throw Exception(
            _isProUser
                ? 'Paid landlords can upload a maximum of $_proMaxImages images per property.'
                : 'Upgrade to Pro to upload up to $_proMaxImages images. Free accounts are limited to $_freeMaxImages.',
          );
        }
        if (!_isProUser) {
          final hasVideo = _selectedFiles.any((f) => _isVideoFilePath(f.path));
          if (hasVideo) {
            throw Exception('Video upload is available on Pro only.');
          }
        }

        final updateResponse = await ApiService.updateProperty(
          propertyId,
          widget.propertyData,
        );
        if (updateResponse['status'] != 'success') {
          throw Exception(
            updateResponse['message'] ?? 'Failed to update property',
          );
        }

        if (_removedImageIds.isNotEmpty) {
          setState(() {
            _uploadStatusText = 'Removing old photos...';
          });
          for (final imageId in _removedImageIds) {
            final removeResp = await ApiService.deletePropertyImage(
              propertyId: propertyId,
              imageId: imageId,
            );
            if (removeResp['status'] != 'success') {
              throw Exception(
                removeResp['message'] ?? 'Failed to remove image',
              );
            }
          }
        }

        if (_selectedFiles.isNotEmpty) {
          final filePaths = _selectedFiles.map((f) => f.path).toList();
          final addResponse = await ApiService.uploadPropertyImages(
            propertyId,
            filePaths,
            onProgress: (done, total) {
              if (!mounted) return;
              setState(() {
                _uploadStatusText = 'Uploading photos $done of $total...';
              });
            },
          );
          if (addResponse['status'] != 'success') {
            throw Exception(
              addResponse['message'] ?? 'Failed to add new images',
            );
          }
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Property updated successfully!')),
          );
          Navigator.of(context).pop();
          Navigator.of(context).pop(true);
        }
      } else {
        final totalImages = _newSelectedImageCount();
        if (totalImages > _maxImagesForPlan) {
          throw Exception(
            _isProUser
                ? 'Paid landlords can upload a maximum of $_proMaxImages images per property.'
                : 'Upgrade to Pro to upload up to $_proMaxImages images. Free accounts are limited to $_freeMaxImages.',
          );
        }
        if (!_isProUser) {
          final hasVideo = _selectedFiles.any((f) => _isVideoFilePath(f.path));
          if (hasVideo) {
            throw Exception('Video upload is available on Pro only.');
          }
        }

        // 1. Create the property
        final createResponse = await ApiService.createProperty(
          widget.propertyData,
        );
        if (createResponse['status'] != 'success') {
          throw Exception(
            createResponse['message'] ?? 'Failed to create property',
          );
        }

        final propertyId = createResponse['property_id'].toString();

        // 2. Upload images/videos in small chunks (more reliable under traffic)
        setState(() {
          _uploadStatusText = 'Uploading photos...';
        });
        final filePaths = _selectedFiles.map((f) => f.path).toList();
        final uploadResponse = await ApiService.uploadPropertyImages(
          propertyId,
          filePaths,
          onProgress: (done, total) {
            if (!mounted) return;
            setState(() {
              _uploadStatusText = 'Uploading photos $done of $total...';
            });
          },
        );

        if (uploadResponse['status'] != 'success') {
          throw Exception(
            uploadResponse['message'] ?? 'Failed to upload images',
          );
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Property added successfully!')),
          );
          Navigator.of(context).pop();
          Navigator.of(context).pop(true);
        }
      }
    } catch (e) {
      if (mounted) {
        final raw = AppError.userMessage(e).trim();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              raw.isNotEmpty
                  ? raw
                  : AppError.userMessage(
                      e,
                      fallback: 'Upload failed. Please try again.',
                    ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageColor = isDark ? const Color(0xFF111315) : const Color(0xFFF7F7F9);
    final surfaceColor = isDark ? const Color(0xFF1B1E22) : Colors.white;
    final primaryTextColor = isDark ? Colors.white : const Color(0xFF1A1C1E);
    final secondaryTextColor = isDark ? Colors.white70 : const Color(0xFF6B7280);
    final borderColor = isDark ? Colors.white12 : const Color(0xFFE5E7EB);
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final totalSelected = _selectedFiles.length + _existingImages.length;

    return Scaffold(
      backgroundColor: pageColor,
      appBar: AppBar(
        title: Text(
          widget.isEditing ? 'Update Listing Media' : 'Listing Photos & Video',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        backgroundColor: brandBrown,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: _isUploading
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: surfaceColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: const CircularProgressIndicator(color: brandGold),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      _uploadStatusText,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: primaryTextColor,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Please keep the app open until upload finishes.',
                      style: TextStyle(fontSize: 13, color: secondaryTextColor),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Add Photos & Video',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: primaryTextColor,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              widget.isEditing
                                  ? 'First photo is used as your listing cover.'
                                  : 'Upload clear room & exterior shots. First photo is your cover.',
                              style: TextStyle(
                                fontSize: 13,
                                color: secondaryTextColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: brandBrown.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '$totalSelected / $_maxImagesForPlan',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark ? brandGold : brandBrown,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (!_isLoadingPlan && !_isProUser)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF262018)
                            : const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark
                              ? const Color(0xFF4A3B22)
                              : const Color(0xFFFFE082),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.workspace_premium_rounded,
                            size: 18,
                            color: Color(0xFFB45309),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Free plan: up to 9 photos. Upgrade to Pro for 10+ photos & video tours.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: isDark
                                    ? const Color(0xFFFDE68A)
                                    : const Color(0xFF5A3D31),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: _pickFiles,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              vertical: 14,
                              horizontal: 12,
                            ),
                            decoration: BoxDecoration(
                              color: surfaceColor,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: borderColor),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: brandBrown.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    Icons.add_photo_alternate_rounded,
                                    size: 20,
                                    color: isDark ? brandGold : brandBrown,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Add Photos',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: primaryTextColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: InkWell(
                          onTap: _pickVideo,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              vertical: 14,
                              horizontal: 12,
                            ),
                            decoration: BoxDecoration(
                              color: surfaceColor,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: borderColor),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: (_isProUser
                                            ? brandBrown
                                            : Colors.grey)
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    _isProUser
                                        ? Icons.videocam_rounded
                                        : Icons.lock_outline_rounded,
                                    size: 20,
                                    color: _isProUser
                                        ? (isDark ? brandGold : brandBrown)
                                        : secondaryTextColor,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Add Video',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: _isProUser
                                          ? primaryTextColor
                                          : secondaryTextColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  if (widget.isEditing) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Current Photos',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: primaryTextColor,
                          ),
                        ),
                        if (_existingImages.isNotEmpty)
                          Text(
                            '${_existingImages.length} saved',
                            style: TextStyle(
                              fontSize: 12,
                              color: secondaryTextColor,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_isLoadingExisting)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12.0),
                        child: CircularProgressIndicator(color: brandGold),
                      )
                    else if (_existingImages.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12.0),
                        child: Text(
                          'No saved photos yet.',
                          style: TextStyle(color: secondaryTextColor),
                        ),
                      )
                    else
                      SizedBox(
                        height: 112,
                        child: GridView.builder(
                          scrollDirection: Axis.horizontal,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 1,
                                mainAxisSpacing: 10,
                                childAspectRatio: 1,
                              ),
                          itemCount: _existingImages.length,
                          itemBuilder: (context, index) {
                            final image = _existingImages[index];
                            final imageUrl = (image['url'] ?? '').toString();
                            return Stack(
                              fit: StackFit.expand,
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: borderColor),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Image.network(
                                    imageUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (context, _, __) =>
                                        const Center(
                                          child: Icon(
                                            Icons.image_not_supported_outlined,
                                          ),
                                        ),
                                  ),
                                ),
                                if (image['is_main'] == true)
                                  Positioned(
                                    bottom: 6,
                                    left: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: brandGold,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'Cover',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.black87,
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: GestureDetector(
                                    onTap: () => _removeExistingImage(image),
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close,
                                        size: 14,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],

                  if (_selectedFiles.isNotEmpty) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          widget.isEditing ? 'New Media to Upload' : 'Selected Media',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: primaryTextColor,
                          ),
                        ),
                        Text(
                          '${_selectedFiles.length} item${_selectedFiles.length == 1 ? '' : 's'}',
                          style: TextStyle(
                            fontSize: 12,
                            color: secondaryTextColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: GridView.builder(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                            ),
                        itemCount: _selectedFiles.length,
                        itemBuilder: (context, index) {
                          final file = _selectedFiles[index];
                          final lower = file.path.toLowerCase();
                          final isVideo =
                              lower.endsWith('.mp4') ||
                              lower.endsWith('.mov') ||
                              lower.endsWith('.m4v');

                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  color: surfaceColor,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: borderColor),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: isVideo
                                    ? Container(
                                        color: isDark
                                            ? Colors.white10
                                            : const Color(0xFF1F2937),
                                        child: const Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.play_circle_fill_rounded,
                                              size: 34,
                                              color: brandGold,
                                            ),
                                            SizedBox(height: 4),
                                            Text(
                                              'Video',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Image.file(
                                        File(file.path),
                                        fit: BoxFit.cover,
                                      ),
                              ),
                              if (index == 0 && !isVideo)
                                Positioned(
                                  bottom: 6,
                                  left: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: brandGold,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Cover',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.black87,
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: GestureDetector(
                                  onTap: () => _removeFile(index),
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.close,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ] else
                    Expanded(
                      child: InkWell(
                        onTap: _pickFiles,
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: surfaceColor,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: brandBrown.withValues(alpha: 0.08),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.add_a_photo_outlined,
                                  size: 36,
                                  color: isDark ? brandGold : brandBrown,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                'No photos selected yet',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: primaryTextColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Tap here to pick property photos (JPG, PNG, WEBP)',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: secondaryTextColor,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
      bottomNavigationBar: _isUploading
          ? null
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: surfaceColor,
                border: Border(top: BorderSide(color: borderColor)),
              ),
              child: SafeArea(
                child: Row(
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryTextColor,
                        side: BorderSide(color: borderColor),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 15,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Back',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: (!widget.isEditing && _selectedFiles.isEmpty)
                            ? null
                            : _submitProperty,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: brandGold,
                          foregroundColor: Colors.black87,
                          disabledBackgroundColor: isDark
                              ? Colors.white12
                              : Colors.grey.shade300,
                          disabledForegroundColor: isDark
                              ? Colors.white54
                              : Colors.black45,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        child: Text(
                          widget.isEditing
                              ? 'Update Property'
                              : 'Publish Property',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
