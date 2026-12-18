import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferred listing country — saved locally and used on Home / Search.
class CountryPreference {
  CountryPreference._();

  static const prefsKey = 'preferred_listing_country_v1';
  static const detectTriedKey = 'preferred_listing_country_detect_tried_v1';
  static const allCountriesLabel = 'All countries';
  static const defaultCountry = 'Zambia';

  static const List<String> africanCountries = [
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

  /// Rough bounding boxes for GPS → country guess (southern/eastern Africa first).
  static const List<_CountryBox> _boxes = [
    _CountryBox('Zimbabwe', -22.5, -15.5, 25.0, 33.1),
    _CountryBox('Zambia', -18.1, -8.2, 21.9, 33.7),
    _CountryBox('Malawi', -17.2, -9.3, 32.6, 35.95),
    _CountryBox('Botswana', -26.95, -17.75, 19.95, 29.4),
    _CountryBox('Namibia', -29.0, -16.9, 11.5, 25.3),
    _CountryBox('South Africa', -35.0, -22.0, 16.3, 33.0),
    _CountryBox('Mozambique', -26.9, -10.4, 30.1, 40.9),
    _CountryBox('Tanzania', -11.8, -0.95, 29.3, 40.5),
    _CountryBox('Kenya', -4.8, 5.1, 33.9, 42.0),
    _CountryBox('Uganda', -1.5, 4.3, 29.5, 35.1),
    _CountryBox('Rwanda', -2.9, -1.0, 28.8, 30.9),
    _CountryBox('Burundi', -4.5, -2.3, 28.95, 30.9),
    _CountryBox('Angola', -18.1, -4.3, 11.6, 24.1),
    _CountryBox('Nigeria', 4.2, 13.9, 2.6, 14.7),
    _CountryBox('Ghana', 4.6, 11.2, -3.3, 1.3),
    _CountryBox('Egypt', 22.0, 31.7, 24.6, 37.0),
    _CountryBox('Morocco', 27.6, 35.95, -13.2, -0.95),
    _CountryBox('Ethiopia', 3.3, 14.9, 32.9, 48.0),
    _CountryBox('Democratic Republic of the Congo', -13.5, 5.4, 12.0, 31.4),
    _CountryBox('Eswatini', -27.4, -25.7, 30.7, 32.2),
    _CountryBox('Lesotho', -30.7, -28.5, 27.0, 29.5),
  ];

  static Future<String> getCountry() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = (prefs.getString(prefsKey) ?? '').trim();
    if (saved.isEmpty) return defaultCountry;
    if (saved == allCountriesLabel) return allCountriesLabel;
    if (africanCountries.contains(saved)) return saved;
    return defaultCountry;
  }

  static Future<void> setCountry(String country) async {
    final prefs = await SharedPreferences.getInstance();
    final value = country.trim().isEmpty ? defaultCountry : country.trim();
    await prefs.setString(prefsKey, value);
  }

  /// Empty string means "all countries" for API query params.
  static Future<String> getCountryFilterParam() async {
    final c = await getCountry();
    if (c == allCountriesLabel) return '';
    return c;
  }

  /// One-shot GPS guess on first launch (does not override a saved choice).
  static Future<String?> maybeDetectAndSave() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(prefsKey)) return null;
    if (prefs.getBool(detectTriedKey) == true) return null;
    await prefs.setBool(detectTriedKey, true);

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 8),
        ),
      );
      final guessed = countryFromLatLng(pos.latitude, pos.longitude);
      if (guessed == null) return null;
      await setCountry(guessed);
      return guessed;
    } catch (_) {
      return null;
    }
  }

  static String? countryFromLatLng(double lat, double lng) {
    for (final box in _boxes) {
      if (lat >= box.south &&
          lat <= box.north &&
          lng >= box.west &&
          lng <= box.east) {
        return box.name;
      }
    }
    return null;
  }
}

class _CountryBox {
  const _CountryBox(this.name, this.south, this.north, this.west, this.east);
  final String name;
  final double south;
  final double north;
  final double west;
  final double east;
}
