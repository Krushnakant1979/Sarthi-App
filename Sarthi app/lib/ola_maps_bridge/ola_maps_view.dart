import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:device_info_plus/device_info_plus.dart';

class OlaMapsView extends StatefulWidget {
  final Function(OlaMapsController) onMapCreated;
  final bool showUserDot;

  const OlaMapsView({
    super.key,
    required this.onMapCreated,
    this.showUserDot = true,
  });

  @override
  State<OlaMapsView> createState() => _OlaMapsViewState();
}

class _OlaMapsViewState extends State<OlaMapsView> {
  bool? _isEmulator;

  @override
  void initState() {
    super.initState();
    _checkEmulator();
  }

  Future<void> _checkEmulator() async {
    final deviceInfo = DeviceInfoPlugin();
    final androidInfo = await deviceInfo.androidInfo;
    setState(() {
      _isEmulator = !androidInfo.isPhysicalDevice;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isEmulator == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return PlatformViewLink(
      viewType: 'sarthi/ola_map',
      surfaceFactory: (context, controller) {
        return AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        );
      },
      onCreatePlatformView: (params) {
        // Physical devices (Impeller/Vulkan) crash with TLHC on MapLibre, so they need Expensive (SurfaceView)
        // Emulators show a pure black screen with Expensive, so they need Surface (TLHC)
        final controller = _isEmulator!
            ? PlatformViewsService.initSurfaceAndroidView(
                id: params.id,
                viewType: 'sarthi/ola_map',
                layoutDirection: TextDirection.ltr,
                creationParams: <String, dynamic>{
                  'showUserDot': widget.showUserDot,
                },
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params.onFocusChanged(true),
              )
            : PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: 'sarthi/ola_map',
                layoutDirection: TextDirection.ltr,
                creationParams: <String, dynamic>{
                  'showUserDot': widget.showUserDot,
                },
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params.onFocusChanged(true),
              );

        controller
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..addOnPlatformViewCreatedListener((id) {
            widget.onMapCreated(OlaMapsController(id));
          })
          ..create();

        return controller;
      },
    );
  }
}

class OlaMapsController {
  final MethodChannel _channel;
  final EventChannel _eventChannel;

  OlaMapsController(int id)
    : _channel = MethodChannel('sarthi/ola_map_$id'),
      _eventChannel = EventChannel('sarthi/ola_map_events_$id');

  Future<void> moveCamera(double lat, double lng, {double zoom = 14.0, double? bearing, double? tilt}) async {
    await _channel.invokeMethod('moveCamera', {
      'lat': lat,
      'lng': lng,
      'zoom': zoom,
      'bearing': ?bearing,
      'tilt': ?tilt,
    });
  }

  Future<void> fitBounds(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) async {
    await _channel.invokeMethod('fitBounds', {
      'lat1': lat1,
      'lng1': lng1,
      'lat2': lat2,
      'lng2': lng2,
    });
  }

  Future<bool> addMarker(
    double lat,
    double lng, {
    String? title,
    bool isPickup = false,
    bool isCaptain = false,
    double heading = 0.0,
    String vehicleType = 'bike',
  }) async {
    final success = await _channel.invokeMethod<bool>('addMarker', {
      'lat': lat,
      'lng': lng,
      'title': title,
      'isPickup': isPickup,
      'isCaptain': isCaptain,
      'heading': heading,
      'vehicleType': vehicleType,
    });
    return success ?? false;
  }

  /// Updates the assigned captain's live location marker on the map with smooth
  /// animated interpolation and dynamic vehicle icon matching [vehicleType].
  Future<void> updateCaptainLocation({
    required double lat,
    required double lng,
    double heading = 0.0,
    required String vehicleType,
  }) async {
    try {
      await _channel.invokeMethod('updateCaptainLocation', {
        'lat': lat,
        'lng': lng,
        'heading': heading,
        'vehicleType': vehicleType,
      });
    } catch (_) {}
  }

  /// Removes the assigned captain's live marker and cancels ongoing animations.
  Future<void> clearCaptainMarker() async {
    try {
      await _channel.invokeMethod('clearCaptainMarker');
    } catch (_) {}
  }

  Future<void> updateUserLocation(
    double lat,
    double lng, {
    double? heading,
  }) async {
    await _channel.invokeMethod('updateUserLocation', {
      'lat': lat,
      'lng': lng,
      'heading': heading,
    });
  }

  Future<void> toggleNativeUserLocation(bool show) async {
    await _channel.invokeMethod('toggleNativeUserLocation', {'show': show});
  }

  Future<void> drawPolyline({
    String? polyline,
    List<Map<String, dynamic>>? points,
    String? color,
  }) async {
    await _channel.invokeMethod('drawPolyline', {
      'polyline': polyline,
      'points': points,
      'color': color,
    });
  }

  Future<void> clearRoute() async {
    await _channel.invokeMethod('clearRoute');
  }

  /// Displays and dynamically updates nearby available vehicle markers on the map.
  Future<void> updateNearbyVehicles(List<Map<String, dynamic>> vehicles) async {
    try {
      await _channel.invokeMethod('updateNearbyVehicles', {
        'vehicles': vehicles,
      });
    } catch (_) {}
  }

  /// Clears all dynamic nearby vehicle markers from the map.
  Future<void> clearNearbyVehicles() async {
    try {
      await _channel.invokeMethod('clearNearbyVehicles');
    } catch (_) {}
  }

  /// Shifts the map's camera focal point so the user marker appears
  /// above a bottom sheet. [bottom] is in logical pixels.
  Future<void> setPadding({
    double top = 0,
    double left = 0,
    double bottom = 0,
    double right = 0,
  }) async {
    try {
      await _channel.invokeMethod('setPadding', {
        'top': top,
        'left': left,
        'bottom': bottom,
        'right': right,
      });
    } catch (_) {
      // Silently ignore if native side doesn't support it yet
    }
  }

  Future<bool> callPhone(String phone) async {
    return await _channel.invokeMethod<bool>('callPhone', {'phone': phone}) ??
        false;
  }

  /// Returns the exact geographic coordinates of the visual focal point (pin tip).
  Future<Map<String, double>?> getCenterCoordinates() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getCenterCoordinates');
      if (res != null && res.containsKey('lat') && res.containsKey('lng')) {
        return {
          'lat': (res['lat'] as num).toDouble(),
          'lng': (res['lng'] as num).toDouble(),
        };
      }
    } catch (_) {}
    return null;
  }

  Stream<dynamic> get mapEvents {
    return _eventChannel.receiveBroadcastStream();
  }
}
