import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_app/features/user/map/data/ola_maps_repository.dart';

void main() {
  group('Ola Maps Directions & Navigation Parsing Tests', () {
    final repo = OlaMapsRepository();

    test('decodePolyline decodes standard encoded polyline without error', () {
      // Encoded polyline representing [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]
      const encoded = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';
      final points = repo.decodePolyline(encoded);
      expect(points.length, 3);
      expect(points[0]['lat'], closeTo(38.5, 0.001));
      expect(points[0]['lng'], closeTo(-120.2, 0.001));
    });

    test('decodePolyline handles empty polyline safely', () {
      final points = repo.decodePolyline('');
      expect(points, isEmpty);
    });

    test('Safely handles String maneuver (Ola Maps API format) without indexing error', () {
      final mockOlaSteps = [
        {
          'instructions': 'Head southeast on Gorakshan Road',
          'maneuver': 'depart',
          'distance': 476,
          'duration': 99,
        },
        {
          'instructions': 'Turn left onto Akola Bypass',
          'maneuver': 'turn-left',
          'distance': 1250,
          'duration': 210,
        },
      ];

      // Simulate Captain / User navigation instruction extraction logic
      Map? targetStep;
      for (var step in mockOlaSteps) {
        if (step is Map) {
          final maneuver = step['maneuver'];
          String? mType;
          if (maneuver is Map) {
            mType = maneuver['type']?.toString();
          } else if (maneuver is String) {
            mType = maneuver;
          }
          if (mType != null && !mType.toLowerCase().contains('depart')) {
            targetStep = step;
            break;
          }
        }
      }

      expect(targetStep, isNotNull);
      expect(targetStep!['instructions'], 'Turn left onto Akola Bypass');
      expect(targetStep['maneuver'], 'turn-left');
    });

    test('Safely handles Map maneuver (OSRM format) without error', () {
      final mockOsrmSteps = [
        {
          'name': 'Gorakshan Road',
          'maneuver': {
            'type': 'depart',
            'modifier': 'straight',
          },
          'distance': 476.0,
          'duration': 99.0,
        },
        {
          'name': 'Akola Bypass',
          'instruction': 'Turn left onto Akola Bypass',
          'maneuver': {
            'type': 'turn',
            'modifier': 'left',
          },
          'distance': 1250.0,
          'duration': 210.0,
        },
      ];

      Map? targetStep;
      for (var step in mockOsrmSteps) {
        if (step is Map) {
          final maneuver = step['maneuver'];
          String? mType;
          if (maneuver is Map) {
            mType = maneuver['type']?.toString();
          } else if (maneuver is String) {
            mType = maneuver;
          }
          if (mType != null && !mType.toLowerCase().contains('depart')) {
            targetStep = step;
            break;
          }
        }
      }

      expect(targetStep, isNotNull);
      expect(targetStep!['name'], 'Akola Bypass');
      expect((targetStep['maneuver'] as Map)['modifier'], 'left');
    });
  });
}
