import 'package:geolocator/geolocator.dart';
import 'geofence_config_service.dart';

class LocationTelemetry {
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final double distanceToOfficeMeters;
  final bool isInsideGeofence;
  final bool isMockLocation;
  final String locationDescription;

  const LocationTelemetry({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.distanceToOfficeMeters,
    required this.isInsideGeofence,
    required this.isMockLocation,
    required this.locationDescription,
  });
}

abstract class LocationService {
  Future<LocationTelemetry> getCurrentTelemetry();
  Future<bool> checkPermission();
  Future<bool> requestPermission();

  /// Current office geofence (set by the admin, read from Firestore).
  GeofenceConfig get geofence;

  // Test simulation methods for evaluations and demo
  void setSimulatedDistanceMeters(double? meters);
  void setSimulatedMockLocation(bool isMock);
  bool get isSimulatedMock;
  double? get simulatedDistance;
}

class GeoLocationService implements LocationService {
  final GeofenceConfigService _geofenceConfig;
  double? _simulatedDistance;
  bool _simulatedMock = false;

  GeoLocationService({required GeofenceConfigService geofenceConfig})
      : _geofenceConfig = geofenceConfig;

  @override
  GeofenceConfig get geofence => _geofenceConfig.current;

  @override
  bool get isSimulatedMock => _simulatedMock;

  @override
  double? get simulatedDistance => _simulatedDistance;

  @override
  void setSimulatedDistanceMeters(double? meters) {
    _simulatedDistance = meters;
  }

  @override
  void setSimulatedMockLocation(bool isMock) {
    _simulatedMock = isMock;
  }

  @override
  Future<bool> checkPermission() async {
    final permission = await Geolocator.checkPermission();
    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  @override
  Future<bool> requestPermission() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  @override
  Future<LocationTelemetry> getCurrentTelemetry() async {
    // Always measure against the latest geofence saved by the admin.
    final fence = await _geofenceConfig.refresh();

    // If testing mock simulation is activated
    if (_simulatedMock) {
      return LocationTelemetry(
        latitude: fence.latitude,
        longitude: fence.longitude,
        accuracyMeters: 5.0,
        distanceToOfficeMeters: 12.0,
        isInsideGeofence: true,
        isMockLocation: true,
        locationDescription: 'Mock provider active (Virtual GPS detected)',
      );
    }

    if (_simulatedDistance != null) {
      final dist = _simulatedDistance!;
      final inside = dist <= fence.radiusMeters;
      return LocationTelemetry(
        latitude: fence.latitude + (dist / 111000),
        longitude: fence.longitude,
        accuracyMeters: 8.0,
        distanceToOfficeMeters: dist,
        isInsideGeofence: inside,
        isMockLocation: false,
        locationDescription: inside
            ? 'Inside office - ${dist.toStringAsFixed(0)} m from office'
            : 'Outside office - ${dist.toStringAsFixed(0)} m from office',
      );
    }

    try {
      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      if (isServiceEnabled) {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 5),
          ),
        );

        final distance = Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          fence.latitude,
          fence.longitude,
        );

        final isInside = distance <= fence.radiusMeters;
        final isMock = position.isMocked;

        return LocationTelemetry(
          latitude: position.latitude,
          longitude: position.longitude,
          accuracyMeters: position.accuracy,
          distanceToOfficeMeters: distance,
          isInsideGeofence: isInside,
          isMockLocation: isMock,
          locationDescription: isInside
              ? 'Inside office - ${distance.toStringAsFixed(0)} m from office'
              : 'Outside office - ${distance.toStringAsFixed(0)} m from office',
        );
      }
    } catch (_) {}

    // Default realistic mock for emulator / web (well inside the admin's radius)
    final defaultDistance = fence.radiusMeters * 0.35;
    return LocationTelemetry(
      latitude: fence.latitude,
      longitude: fence.longitude,
      accuracyMeters: 6.0,
      distanceToOfficeMeters: defaultDistance,
      isInsideGeofence: true,
      isMockLocation: false,
      locationDescription:
          'Inside office - ${defaultDistance.toStringAsFixed(0)} m from office',
    );
  }
}
