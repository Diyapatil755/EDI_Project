import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../core/constants/app_constants.dart';

/// Office geofence (centre + radius) as set by the admin panel.
///
/// The admin panel (admin/admin.html) saves it to Firestore at
/// `config/geofence` with the fields `lat`, `lng` and `radius` (metres).
class GeofenceConfig {
  final double latitude;
  final double longitude;
  final double radiusMeters;

  /// true  -> values came from the admin's Firestore entry.
  /// false -> admin has not set a geofence yet (or it could not be read),
  ///          so the defaults in [AppConstants] are being used.
  final bool isFromAdmin;

  const GeofenceConfig({
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    required this.isFromAdmin,
  });

  /// Used only until the admin's geofence has been loaded.
  static const GeofenceConfig fallback = GeofenceConfig(
    latitude: AppConstants.defaultOfficeLatitude,
    longitude: AppConstants.defaultOfficeLongitude,
    radiusMeters: AppConstants.defaultGeofenceRadiusMeters,
    isFromAdmin: false,
  );

  /// Reads the document written by the admin panel.
  /// Returns null if any field is missing or invalid.
  static GeofenceConfig? tryParse(Map<String, dynamic>? data) {
    if (data == null) return null;
    final lat = data['lat'];
    final lng = data['lng'];
    final radius = data['radius'];
    if (lat is! num || lng is! num || radius is! num) return null;
    if (radius <= 0) return null;
    return GeofenceConfig(
      latitude: lat.toDouble(),
      longitude: lng.toDouble(),
      radiusMeters: radius.toDouble(),
      isFromAdmin: true,
    );
  }
}

/// Loads the admin-configured geofence from Firestore and keeps it up to date.
class GeofenceConfigService {
  final FirebaseFirestore _firestore;
  final StreamController<GeofenceConfig> _changes =
      StreamController<GeofenceConfig>.broadcast();
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  GeofenceConfig _current = GeofenceConfig.fallback;

  GeofenceConfigService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  /// Latest known geofence (admin values once loaded, defaults before that).
  GeofenceConfig get current => _current;

  /// Fires whenever the admin changes the geofence.
  Stream<GeofenceConfig> get changes => _changes.stream;

  DocumentReference<Map<String, dynamic>> get _doc => _firestore
      .collection(AppConstants.geofenceConfigCollection)
      .doc(AppConstants.geofenceConfigDocId);

  /// Listen for live updates, so a change in the admin panel reaches the app
  /// without restarting it. Call after the user has signed in.
  void startListening() {
    _sub ??= _doc.snapshots().listen(
      _apply,
      onError: (_) {
        // e.g. permission-denied before sign-in: allow a later retry.
        _sub = null;
      },
    );
  }

  /// One-time fetch of the latest geofence. Keeps the last known value if
  /// Firestore can't be reached (offline, rules not deployed, etc).
  Future<GeofenceConfig> refresh() async {
    try {
      _apply(await _doc.get());
    } catch (_) {}
    return _current;
  }

  void _apply(DocumentSnapshot<Map<String, dynamic>> snap) {
    final parsed = GeofenceConfig.tryParse(snap.data());
    if (parsed == null) return;
    final changed = !_current.isFromAdmin ||
        parsed.latitude != _current.latitude ||
        parsed.longitude != _current.longitude ||
        parsed.radiusMeters != _current.radiusMeters;
    _current = parsed;
    // Only notify on a real change, otherwise listeners that re-fetch the
    // location (which calls refresh()) would loop forever.
    if (changed) _changes.add(parsed);
  }

  void dispose() {
    _sub?.cancel();
    _changes.close();
  }
}
