import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' show Platform;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'dealer_image_upload_screen.dart';

class DealerAddPropertyScreen extends StatefulWidget {
  final Map<String, dynamic>? propertyToEdit;

  const DealerAddPropertyScreen({super.key, this.propertyToEdit});

  @override
  State<DealerAddPropertyScreen> createState() =>
      _DealerAddPropertyScreenState();
}

class _DealerAddPropertyScreenState extends State<DealerAddPropertyScreen> {
  final _formKey = GlobalKey<FormState>();

  // Form controllers
  final _titleController = TextEditingController();
  final _priceController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _bedroomsController = TextEditingController();
  final _bathroomsController = TextEditingController();
  final _totalRoomsController = TextEditingController();
  final _sizeController = TextEditingController();
  final _cityController = TextEditingController();
  final _countryController = TextEditingController();
  final _addressController = TextEditingController();
  final _videoUrlController = TextEditingController();

  // New controllers for specific categories
  final _capacityController = TextEditingController();
  final _peoplePerRoomController = TextEditingController();
  final _eventTypeController = TextEditingController();

  bool _cateringAvailable = false;
  bool _equipmentAvailable = false;

  String _currency = 'ZMW';
  String _propertyType = 'Apartment';
  String _purpose = 'Rent';

  final List<String> _propertyTypes = [
    'House',
    'Apartment',
    'Boarding Houses',
    'Wedding Lodges',
    'Studios',
    'Land for Sale',
    'Shop / Commercial',
    'Office Space',
    'Zed Bine',
  ];

  final List<String> _purposes = [
    'Rent',
    'Sale',
    'Service',
    'Auction',
    'Lease',
  ];

  final List<String> _amenitiesOptions = [
    'WiFi',
    'Parking',
    'Swimming Pool',
    'Gym',
    'Air Conditioning',
    'Security',
    'Balcony',
    'Furnished',
  ];
  final List<String> _selectedAmenities = [];

  final List<String> _africanCountries = [
    'Algeria',
    'Angola',
    'Benin',
    'Botswana',
    'Burkina Faso',
    'Burundi',
    'Cabo Verde',
    'Cameroon',
    'Central African Republic',
    'Chad',
    'Comoros',
    'Congo (Congo-Brazzaville)',
    'Democratic Republic of the Congo',
    'Djibouti',
    'Egypt',
    'Equatorial Guinea',
    'Eritrea',
    'Eswatini',
    'Ethiopia',
    'Gabon',
    'Gambia',
    'Ghana',
    'Guinea',
    'Guinea-Bissau',
    'Ivory Coast',
    'Kenya',
    'Lesotho',
    'Liberia',
    'Libya',
    'Madagascar',
    'Malawi',
    'Mali',
    'Mauritania',
    'Mauritius',
    'Morocco',
    'Mozambique',
    'Namibia',
    'Niger',
    'Nigeria',
    'Rwanda',
    'Sao Tome and Principe',
    'Senegal',
    'Seychelles',
    'Sierra Leone',
    'Somalia',
    'South Africa',
    'South Sudan',
    'Sudan',
    'Tanzania',
    'Togo',
    'Tunisia',
    'Uganda',
    'Zambia',
    'Zimbabwe',
  ];
  String _selectedCountry = 'Zambia';

  // Google Maps
  GoogleMapController? _mapController;
  LatLng _selectedLocation = const LatLng(
    -15.3875,
    28.3228,
  ); // Default to Lusaka, Zambia
  Set<Marker> _markers = {};
  bool get _isEditing => widget.propertyToEdit != null;

  @override
  void initState() {
    super.initState();
    _prefillForEdit();
    _markers.add(
      Marker(
        markerId: const MarkerId('selected_location'),
        position: _selectedLocation,
        draggable: true,
        onDragEnd: (newPosition) {
          setState(() {
            _selectedLocation = newPosition;
          });
        },
      ),
    );
  }

  void _prefillForEdit() {
    final property = widget.propertyToEdit;
    if (property == null) return;

    String mapType(dynamic rawType) {
      final type = (rawType ?? '').toString().trim().toLowerCase();
      if (type.contains('apartment')) return 'Apartment';
      if (type.contains('boarding')) return 'Boarding Houses';
      if (type.contains('wedding')) return 'Wedding Lodges';
      if (type.contains('studio')) return 'Studios';
      if (type.contains('land')) return 'Land for Sale';
      if (type.contains('shop') || type.contains('commercial'))
        return 'Shop / Commercial';
      if (type.contains('office')) return 'Office Space';
      if (type == 'salon' ||
          type == 'gadget' ||
          type == 'other_service' ||
          type == 'mechanic')
        return 'Zed Bine';
      return 'House';
    }

    String mapPurpose(dynamic rawPurpose, String propertyType) {
      final purpose = (rawPurpose ?? '').toString().trim().toLowerCase();
      if (purpose.contains('sale') || purpose == 'sell') return 'Sale';
      if (purpose.contains('service')) return 'Service';
      if (purpose.contains('auction')) return 'Auction';
      if (purpose.contains('lease')) return 'Lease';
      if (purpose.contains('rent')) {
        if (propertyType == 'Wedding Lodges' || propertyType == 'Studios') {
          return 'Service';
        }
        return 'Rent';
      }
      return 'Rent';
    }

    _titleController.text = (property['title'] ?? '').toString();
    _priceController.text = (property['price'] ?? '').toString();
    _descriptionController.text = (property['description'] ?? '').toString();
    _bedroomsController.text = (property['bedrooms'] ?? '').toString();
    _bathroomsController.text = (property['bathrooms'] ?? '').toString();
    _totalRoomsController.text = (property['rooms'] ?? '').toString();
    _sizeController.text = (property['size_sqm'] ?? property['size'] ?? '')
        .toString();
    _cityController.text = (property['city'] ?? '').toString();
    _addressController.text =
        (property['location'] ?? property['address'] ?? '').toString();
    _videoUrlController.text = (property['video_url'] ?? '').toString();
    _capacityController.text = (property['capacity'] ?? '').toString();
    _peoplePerRoomController.text = (property['people_per_room'] ?? '')
        .toString();
    _eventTypeController.text = (property['event_type'] ?? '').toString();

    // Reverse map for Zed Bine
    final rawType = (property['property_type'] ?? property['type'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (rawType == 'salon') _eventTypeController.text = 'Salon & Beauty';
    if (rawType == 'gadget') _eventTypeController.text = 'Gadgets';
    if (rawType == 'mechanic') _eventTypeController.text = 'Repairs';
    if (rawType == 'other_service')
      _eventTypeController.text = 'Other Services';

    _propertyType = mapType(property['property_type'] ?? property['type']);
    _purpose = mapPurpose(
      property['listing_purpose'] ?? property['purpose'],
      _propertyType,
    );
    _currency = ((property['currency'] ?? 'ZMW').toString().trim().isEmpty)
        ? 'ZMW'
        : (property['currency'] ?? 'ZMW').toString().trim();
    final incomingCountry =
        ((property['country'] ?? 'Zambia').toString().trim().isEmpty)
        ? 'Zambia'
        : (property['country'] ?? 'Zambia').toString().trim();
    _selectedCountry = _africanCountries.contains(incomingCountry)
        ? incomingCountry
        : 'Zambia';

    final amenitiesRaw = (property['amenities'] ?? '').toString();
    if (amenitiesRaw.isNotEmpty) {
      _selectedAmenities
        ..clear()
        ..addAll(
          amenitiesRaw
              .split(',')
              .map((a) => a.trim())
              .where((a) => a.isNotEmpty),
        );
    }

    _cateringAvailable =
        (property['catering_available']?.toString() == '1') ||
        property['catering_available'] == true;
    _equipmentAvailable =
        (property['equipment_available']?.toString() == '1') ||
        property['equipment_available'] == true;

    final lat = double.tryParse((property['latitude'] ?? '').toString());
    final lng = double.tryParse((property['longitude'] ?? '').toString());
    if (lat != null && lng != null) {
      _selectedLocation = LatLng(lat, lng);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _priceController.dispose();
    _descriptionController.dispose();
    _bedroomsController.dispose();
    _bathroomsController.dispose();
    _totalRoomsController.dispose();
    _sizeController.dispose();
    _cityController.dispose();
    // Country is now a string dropdown value, so no controller to dispose
    _addressController.dispose();
    _videoUrlController.dispose();
    _capacityController.dispose();
    _peoplePerRoomController.dispose();
    _eventTypeController.dispose();
    super.dispose();
  }

  void _saveAndContinue() {
    if (_formKey.currentState!.validate()) {
      // Map frontend types to backend expected values or just pass them as is.
      // Backend expects specific fields based on property_type:

      final propertyData = {
        'title': _titleController.text,
        'price': _priceController.text,
        'currency': _currency,
        'property_type':
            _propertyType, // e.g., 'Boarding Houses', 'Wedding Lodges', 'Studios'
        'listing_purpose': _purpose.toLowerCase(),
        'description': _descriptionController.text,
        'location': _addressController.text, // API expects 'location'
        'city': _cityController.text,
        'country': _selectedCountry,
        'video_url': _videoUrlController.text,
        'amenities': _selectedAmenities.join(
          ',',
        ), // Convert list to comma-separated string for API
        'latitude': _selectedLocation.latitude.toString(),
        'longitude': _selectedLocation.longitude.toString(),
      };

      if (_propertyType == 'Apartment' || _propertyType == 'House') {
        propertyData['bedrooms'] = _bedroomsController.text;
        propertyData['bathrooms'] = _bathroomsController.text;
        propertyData['rooms'] = _totalRoomsController.text;
        propertyData['size_sqm'] = _sizeController.text;
      } else if (_propertyType == 'Boarding Houses') {
        propertyData['capacity'] = _capacityController.text;
        propertyData['people_per_room'] = _peoplePerRoomController.text;
        propertyData['rooms'] = _totalRoomsController.text;
        propertyData['size_sqm'] = _sizeController.text;
      } else if (_propertyType == 'Wedding Lodges' ||
          _propertyType == 'Studios') {
        propertyData['capacity'] = _capacityController.text;
        propertyData['event_type'] = _eventTypeController.text;
        propertyData['catering_available'] = _cateringAvailable ? '1' : '0';
        propertyData['equipment_available'] = _equipmentAvailable ? '1' : '0';
        propertyData['size_sqm'] = _sizeController.text;
      } else if (_propertyType == 'Zed Bine') {
        // Map Zed Bine subcategories to actual property_type in backend
        if (_eventTypeController.text == 'Salon & Beauty') {
          propertyData['property_type'] = 'salon';
        } else if (_eventTypeController.text == 'Gadgets') {
          propertyData['property_type'] = 'gadget';
        } else if (_eventTypeController.text == 'Repairs') {
          propertyData['property_type'] = 'mechanic';
        } else {
          propertyData['property_type'] = 'other_service';
        }
        propertyData['listing_purpose'] =
            'service'; // Always force purpose to service
      } else {
        propertyData['rooms'] = _totalRoomsController.text;
        propertyData['size_sqm'] = _sizeController.text;
      }

      // Proceed to image upload step
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => DealerImageUploadScreen(
            propertyData: propertyData,
            propertyId: _isEditing
                ? widget.propertyToEdit!['id']?.toString()
                : null,
            isEditing: _isEditing,
          ),
        ),
      );
    }
  }

  bool _containsPhoneNumber(String text) {
    final matches = RegExp(r'\+?\d[\d\s\-\(\)]{7,}\d').allMatches(text);
    for (final m in matches) {
      final chunk = m.group(0) ?? '';
      final digits = chunk.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 9 && digits.length <= 15) return true;
    }
    return false;
  }

  Widget _buildLabel(String text, {bool required = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7.0),
      child: RichText(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : const Color(0xFF1F2937),
            fontSize: 13.5,
          ),
          children: [
            if (required)
              const TextSpan(
                text: ' *',
                style: TextStyle(color: Color(0xFFDC2626)),
              ),
          ],
        ),
      ),
    );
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

    final modernInputTheme = Theme.of(context).inputDecorationTheme.copyWith(
      filled: true,
      fillColor: surfaceColor,
      hintStyle: TextStyle(color: secondaryTextColor, fontSize: 13.5),
      labelStyle: TextStyle(color: primaryTextColor, fontSize: 14),
      prefixIconColor: secondaryTextColor,
      suffixIconColor: secondaryTextColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: brandGold, width: 1.6),
      ),
    );

    return Scaffold(
      backgroundColor: pageColor,
      appBar: AppBar(
        title: Text(
          _isEditing ? 'Edit Listing' : 'Add New Listing',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        backgroundColor: brandBrown,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Theme(
        data: Theme.of(context).copyWith(
          canvasColor: surfaceColor,
          inputDecorationTheme: modernInputTheme,
          textTheme: Theme.of(context).textTheme.apply(
            bodyColor: primaryTextColor,
            displayColor: primaryTextColor,
          ),
        ),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Step 1 of 2 modern header card
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: surfaceColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: borderColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _isEditing
                                  ? 'Step 1 of 2 · Update Details'
                                  : 'Step 1 of 2 · Property Details',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: primaryTextColor,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: brandGold.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                'Next: Photos',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? brandGold : brandBrown,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            value: 0.5,
                            minHeight: 6,
                            backgroundColor: borderColor,
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              brandGold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _buildLabel('Property Title', required: true),
                  TextFormField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      hintText: 'e.g. Modern 3-Bedroom House in Kabulonga',
                    ),
                    validator: (value) =>
                        value!.isEmpty ? 'Please enter a title' : null,
                  ),
                  const SizedBox(height: 20),

                LayoutBuilder(
                  builder: (context, constraints) {
                    final isSmallScreen = constraints.maxWidth < 600;

                    return Wrap(
                      spacing: 24,
                      runSpacing: 24,
                      children: [
                        SizedBox(
                          width: isSmallScreen
                              ? double.infinity
                              : (constraints.maxWidth - 48) / 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildLabel('Price', required: true),
                              TextFormField(
                                controller: _priceController,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFFFC107),
                                    ),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 12,
                                  ),
                                  prefixIcon: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.only(
                                          left: 12.0,
                                          right: 4.0,
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: DropdownButton<String>(
                                            value: _currency,
                                            icon: const Icon(
                                              Icons.arrow_drop_down,
                                              size: 20,
                                            ),
                                            isDense: true,
                                            items: ['ZMW', 'USD']
                                                .map(
                                                  (c) => DropdownMenuItem(
                                                    value: c,
                                                    child: Text(
                                                      c,
                                                      style: const TextStyle(
                                                        fontSize: 14,
                                                      ),
                                                    ),
                                                  ),
                                                )
                                                .toList(),
                                            onChanged: (val) {
                                              setState(() {
                                                _currency = val!;
                                              });
                                            },
                                          ),
                                        ),
                                      ),
                                      Container(
                                        height: 24,
                                        width: 1,
                                        color: borderColor,
                                        margin: const EdgeInsets.only(
                                          right: 8.0,
                                        ),
                                      ),
                                    ],
                                  ),
                                  prefixIconConstraints: const BoxConstraints(
                                    minWidth: 0,
                                    minHeight: 0,
                                  ),
                                ),
                                validator: (value) =>
                                    value!.isEmpty ? 'Required' : null,
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: isSmallScreen
                              ? double.infinity
                              : (constraints.maxWidth - 48) / 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildLabel('Property Type', required: true),
                              DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _propertyType,
                                decoration: InputDecoration(
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                    ),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                ),
                                items: _propertyTypes
                                    .map(
                                      (t) => DropdownMenuItem(
                                        value: t,
                                        child: Text(
                                          t,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 14),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  setState(() {
                                    _propertyType = val!;
                                    if (_propertyType == 'Wedding Lodges' ||
                                        _propertyType == 'Studios' ||
                                        _propertyType == 'Zed Bine') {
                                      _purpose = 'Service';
                                    } else if (_propertyType == 'Land for Sale') {
                                      _purpose = 'Sale';
                                    } else if (_purpose == 'Service') {
                                      _purpose = 'Rent';
                                    }
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: isSmallScreen
                              ? double.infinity
                              : (constraints.maxWidth - 48) / 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildLabel('Purpose', required: true),
                              DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _purpose,
                                decoration: InputDecoration(
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                    ),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                ),
                                items: _purposes
                                    .map(
                                      (p) => DropdownMenuItem(
                                        value: p,
                                        child: Text(
                                          p,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 14),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged:
                                    (_propertyType == 'Wedding Lodges' ||
                                        _propertyType == 'Studios' ||
                                        _propertyType == 'Zed Bine')
                                    ? null
                                    : (val) => setState(() => _purpose = val!),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),

                _buildLabel('Description'),
                TextFormField(
                  controller: _descriptionController,
                  maxLines: 4,
                  decoration: InputDecoration(
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: borderColor),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  validator: (value) {
                    final v = (value ?? '').trim();
                    if (v.isEmpty) return 'Please enter a description';
                    if (_containsPhoneNumber(v)) {
                      return 'Please remove phone numbers from the description';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 24),

                // Dynamic Fields Based on Property Type
                if (_propertyType == 'Apartment' ||
                    _propertyType == 'House') ...[
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLabel('Bedrooms'),
                            TextFormField(
                              controller: _bedroomsController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLabel('Bathrooms'),
                            TextFormField(
                              controller: _bathroomsController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLabel('Total Rooms'),
                            TextFormField(
                              controller: _totalRoomsController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLabel('Size (sqm)'),
                            TextFormField(
                              controller: _sizeController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: borderColor,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ] else if (_propertyType == 'Boarding Houses') ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _capacityController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Total Capacity',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextFormField(
                          controller: _peoplePerRoomController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'People per Room',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ] else if (_propertyType == 'Wedding Lodges' ||
                    _propertyType == 'Studios') ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _capacityController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Capacity (People)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextFormField(
                          controller: _eventTypeController,
                          decoration: const InputDecoration(
                            labelText: 'Event Type (e.g., Weddings)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: CheckboxListTile(
                          title: const Text(
                            'Catering Available',
                            style: TextStyle(fontSize: 14),
                          ),
                          value: _cateringAvailable,
                          onChanged: (val) =>
                              setState(() => _cateringAvailable = val ?? false),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                        ),
                      ),
                      Expanded(
                        child: CheckboxListTile(
                          title: const Text(
                            'Equipment Available',
                            style: TextStyle(fontSize: 14),
                          ),
                          value: _equipmentAvailable,
                          onChanged: (val) => setState(
                            () => _equipmentAvailable = val ?? false,
                          ),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ] else if (_propertyType == 'Zed Bine') ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          decoration: const InputDecoration(
                            labelText: 'Service Type',
                            border: OutlineInputBorder(),
                          ),
                          value:
                              [
                                'Salon & Beauty',
                                'Gadgets',
                                'Repairs',
                                'Other Services',
                              ].contains(_eventTypeController.text)
                              ? _eventTypeController.text
                              : 'Other Services',
                          items:
                              [
                                    'Salon & Beauty',
                                    'Gadgets',
                                    'Repairs',
                                    'Other Services',
                                  ]
                                  .map(
                                    (c) => DropdownMenuItem(
                                      value: c,
                                      child: Text(
                                        c,
                                        style: const TextStyle(fontSize: 14),
                                      ),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (val) {
                            setState(() {
                              _eventTypeController.text =
                                  val ?? 'Other Services';
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ] else ...[
                  // Default for Commercial, Land, etc.
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _totalRoomsController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Total Rooms',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextFormField(
                          controller: _sizeController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Size (sqft/sqm)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],

                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildLabel('City', required: true),
                          TextFormField(
                            controller: _cityController,
                            decoration: InputDecoration(
                              hintText: 'e.g. Lusaka',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: borderColor,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: borderColor,
                                ),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                            validator: (value) =>
                                value!.isEmpty ? 'Required' : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildLabel('Country', required: true),
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            value: _selectedCountry,
                            decoration: InputDecoration(
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: borderColor,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: borderColor,
                                ),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                            ),
                            items: _africanCountries
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(
                                      c,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (val) =>
                                setState(() => _selectedCountry = val!),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                _buildLabel('Address / Location', required: true),
                TextFormField(
                  controller: _addressController,
                  decoration: InputDecoration(
                    hintText: 'Specific Area, Street',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: borderColor),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  validator: (value) => value!.isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 8),
                Text(
                  'Click on the map to pin the exact location.',
                  style: TextStyle(color: secondaryTextColor, fontSize: 12),
                ),
                const SizedBox(height: 16),

                // Map Placeholder
                Container(
                  height: 250,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF1E1E1E)
                        : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
                        ? GoogleMap(
                            initialCameraPosition: CameraPosition(
                              target: _selectedLocation,
                              zoom: 14.0,
                            ),
                            markers: _markers,
                            onMapCreated: (GoogleMapController controller) {
                              _mapController = controller;
                            },
                            onTap: (LatLng location) {
                              setState(() {
                                _selectedLocation = location;
                                _markers.clear();
                                _markers.add(
                                  Marker(
                                    markerId: const MarkerId(
                                      'selected_location',
                                    ),
                                    position: _selectedLocation,
                                    draggable: true,
                                    onDragEnd: (newPosition) {
                                      setState(() {
                                        _selectedLocation = newPosition;
                                      });
                                    },
                                  ),
                                );
                              });
                            },
                          )
                        : Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.map_outlined,
                                  size: 48,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.grey.shade400,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Interactive Map unavailable on this device.',
                                  style: TextStyle(color: secondaryTextColor),
                                ),
                                Text(
                                  'Coordinates: ${_selectedLocation.latitude}, ${_selectedLocation.longitude}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: primaryTextColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 24),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildLabel('Amenities'),
                    if (_selectedAmenities.isNotEmpty)
                      Text(
                        '${_selectedAmenities.length} selected',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: secondaryTextColor,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8.0,
                  runSpacing: 8.0,
                  children: _amenitiesOptions.map((amenity) {
                    final isSelected = _selectedAmenities.contains(amenity);
                    return FilterChip(
                      label: Text(
                        amenity,
                        style: TextStyle(
                          color: isSelected
                              ? Colors.black87
                              : primaryTextColor,
                          fontSize: 13,
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      selected: isSelected,
                      onSelected: (bool selected) {
                        setState(() {
                          if (selected) {
                            _selectedAmenities.add(amenity);
                          } else {
                            _selectedAmenities.remove(amenity);
                          }
                        });
                      },
                      selectedColor: brandGold,
                      backgroundColor: surfaceColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: isSelected ? brandGold : borderColor,
                        ),
                      ),
                      checkmarkColor: Colors.black87,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 22),

                _buildLabel('Video Tour URL (Optional)'),
                TextFormField(
                  controller: _videoUrlController,
                  decoration: const InputDecoration(
                    hintText: 'https://youtube.com/...',
                    prefixIcon: Icon(Icons.link_rounded, size: 20),
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
      ),
      bottomNavigationBar: Container(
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
                    horizontal: 20,
                    vertical: 15,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _saveAndContinue,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  iconAlignment: IconAlignment.end,
                  label: Text(
                    _isEditing ? 'Next: Manage Media' : 'Next: Add Photos',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: brandGold,
                    foregroundColor: Colors.black87,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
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
