import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sarthi_app/features/user/rides/presentation/ride_providers.dart';

void main() {
  group('Real-Time Captain Tracking & Dynamic Vehicle Icon Tests', () {
    test('Tracking is inactive when ride is in searching or pending status', () async {
      final container = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_123',
              'status': 'searching',
              'assignedCaptainId': null,
              'vehicleType': 'bike',
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(assignedCaptainLocationProvider, (_, __) {});
      await container.read(activeRideProvider.future);

      final trackingData = container.read(assignedCaptainLocationProvider);
      expect(trackingData.value, isNull);
    });

    test('Tracking is inactive when ride is completed or cancelled', () async {
      final containerCompleted = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_123',
              'status': 'completed',
              'assignedCaptainId': 'captain_456',
              'vehicleType': 'auto',
            }),
          ),
        ],
      );
      addTearDown(containerCompleted.dispose);

      containerCompleted.listen(assignedCaptainLocationProvider, (_, __) {});
      await containerCompleted.read(activeRideProvider.future);

      expect(containerCompleted.read(assignedCaptainLocationProvider).value, isNull);

      final containerCancelled = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_123',
              'status': 'cancelled',
              'assignedCaptainId': 'captain_456',
              'vehicleType': 'auto',
            }),
          ),
        ],
      );
      addTearDown(containerCancelled.dispose);

      containerCancelled.listen(assignedCaptainLocationProvider, (_, __) {});
      await containerCancelled.read(activeRideProvider.future);

      expect(containerCancelled.read(assignedCaptainLocationProvider).value, isNull);
    });

    test('Tracking activates when ride is accepted and uses accepted vehicleType as source of truth', () async {
      final container = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_101',
              'status': 'accepted',
              'assignedCaptainId': 'captain_999',
              'vehicleType': 'auto', // User booked Auto ride
            }),
          ),
          captainLiveLocationProvider('captain_999').overrideWith(
            (ref) => Stream.value({
              'lat': 12.971598,
              'lng': 77.594562,
              'heading': 90.0,
              'vehicleType': 'bike', // Even if captain profile in RTDB says bike
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(assignedCaptainLocationProvider, (_, __) {});
      await container.read(activeRideProvider.future);
      await container.read(captainLiveLocationProvider('captain_999').future);

      final trackingData = container.read(assignedCaptainLocationProvider).value;
      expect(trackingData, isNotNull);
      expect(trackingData!['captainId'], equals('captain_999'));
      expect(trackingData['lat'], equals(12.971598));
      expect(trackingData['lng'], equals(77.594562));
      expect(trackingData['heading'], equals(90.0));
      // Source of truth MUST be the ride request's vehicle type ('auto')
      expect(trackingData['vehicleType'], equals('auto'));
      expect(trackingData['rideStatus'], equals('accepted'));
    });

    test('Tracking maintains correct vehicle icon for parcel delivery throughout active ride', () async {
      for (final status in ['accepted', 'arriving', 'arrived', 'in_progress']) {
        final container = ProviderContainer(
          overrides: [
            currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
            activeRideProvider.overrideWith(
              (ref) => Stream.value({
                'id': 'ride_parcel_001',
                'status': status,
                'assignedCaptainId': 'captain_parcel_1',
                'vehicleType': 'parcel', // Parcel delivery
              }),
            ),
            captainLiveLocationProvider('captain_parcel_1').overrideWith(
              (ref) => Stream.value({
                'lat': 12.9352,
                'lng': 77.6245,
                'heading': 180.0,
                'vehicleType': 'bike',
              }),
            ),
          ],
        );

        container.listen(assignedCaptainLocationProvider, (_, __) {});
        await container.read(activeRideProvider.future);
        await container.read(captainLiveLocationProvider('captain_parcel_1').future);

        final data = container.read(assignedCaptainLocationProvider).value;
        expect(data, isNotNull, reason: 'Failed for status: $status');
        expect(data!['vehicleType'], equals('parcel'), reason: 'Parcel type mismatch for status: $status');
        expect(data['rideStatus'], equals(status));

        container.dispose();
      }
    });

    test('Tracking maintains correct vehicle icon for cab/car rides', () async {
      final container = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_cab_001',
              'status': 'in_progress',
              'assignedCaptainId': 'captain_cab_1',
              'vehicleType': 'cab', // Cab ride
            }),
          ),
          captainLiveLocationProvider('captain_cab_1').overrideWith(
            (ref) => Stream.value({
              'lat': 12.9352,
              'lng': 77.6245,
              'heading': 270.0,
              'vehicleType': 'car',
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(assignedCaptainLocationProvider, (_, __) {});
      await container.read(activeRideProvider.future);
      await container.read(captainLiveLocationProvider('captain_cab_1').future);

      final data = container.read(assignedCaptainLocationProvider).value;
      expect(data, isNotNull);
      expect(data!['vehicleType'], equals('cab'));
      expect(data['rideStatus'], equals('in_progress'));
      expect(data['heading'], equals(270.0));
    });

    test('Tracking continuously updates coordinates as captain moves in real-time', () async {
      final controller = StreamController<Map<String, dynamic>?>();

      final container = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_live_move',
              'status': 'in_progress',
              'assignedCaptainId': 'captain_mover',
              'vehicleType': 'bike',
            }),
          ),
          captainLiveLocationProvider('captain_mover').overrideWith(
            (ref) => controller.stream,
          ),
        ],
      );
      addTearDown(() {
        controller.close();
        container.dispose();
      });

      container.listen(assignedCaptainLocationProvider, (_, __) {});
      await container.read(activeRideProvider.future);

      // 1. Initial position
      controller.add({
        'lat': 12.9100,
        'lng': 77.6000,
        'heading': 0.0,
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));

      var data = container.read(assignedCaptainLocationProvider).value;
      expect(data?['lat'], equals(12.9100));
      expect(data?['lng'], equals(77.6000));
      expect(data?['vehicleType'], equals('bike'));

      // 2. Captain travels along road to coordinate 2
      controller.add({
        'lat': 12.9125,
        'lng': 77.6015,
        'heading': 45.0,
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));

      data = container.read(assignedCaptainLocationProvider).value;
      expect(data?['lat'], equals(12.9125));
      expect(data?['lng'], equals(77.6015));
      expect(data?['heading'], equals(45.0));

      // 3. Captain travels to destination coordinate 3
      controller.add({
        'lat': 12.9150,
        'lng': 77.6030,
        'heading': 90.0,
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));

      data = container.read(assignedCaptainLocationProvider).value;
      expect(data?['lat'], equals(12.9150));
      expect(data?['lng'], equals(77.6030));
      expect(data?['heading'], equals(90.0));
      expect(data?['vehicleType'], equals('bike'));
    });

    test('Tracking handles fallback captainId key when assignedCaptainId is omitted', () async {
      final container = ProviderContainer(
        overrides: [
          currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
          activeRideProvider.overrideWith(
            (ref) => Stream.value({
              'id': 'ride_fb_1',
              'status': 'accepted',
              'captainId': 'captain_fallback_77', // Using 'captainId' instead of 'assignedCaptainId'
              'vehicleType': 'cab',
            }),
          ),
          captainLiveLocationProvider('captain_fallback_77').overrideWith(
            (ref) => Stream.value({
              'latitude': 12.9200,
              'longitude': 77.6100,
              'bearing': 270.0,
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(assignedCaptainLocationProvider, (_, __) {});
      await container.read(activeRideProvider.future);
      await container.read(captainLiveLocationProvider('captain_fallback_77').future);

      final data = container.read(assignedCaptainLocationProvider).value;
      expect(data, isNotNull);
      expect(data!['captainId'], equals('captain_fallback_77'));
      expect(data['lat'], equals(12.9200));
      expect(data['lng'], equals(77.6100));
      expect(data['heading'], equals(270.0));
      expect(data['vehicleType'], equals('cab'));
    });

    test('Tracking persists across extended in-trip statuses (started, picked_up, active)', () async {
      for (final st in ['started', 'picked_up', 'active']) {
        final container = ProviderContainer(
          overrides: [
            currentRideStreamProvider.overrideWith((ref) => Stream.value(null)),
            activeRideProvider.overrideWith(
              (ref) => Stream.value({
                'id': 'ride_ext_$st',
                'status': st,
                'assignedCaptainId': 'captain_ext',
                'vehicleType': 'bike',
              }),
            ),
            captainLiveLocationProvider('captain_ext').overrideWith(
              (ref) => Stream.value({
                'lat': 12.9500,
                'lng': 77.6500,
                'heading': 120.0,
              }),
            ),
          ],
        );

        container.listen(assignedCaptainLocationProvider, (_, __) {});
        await container.read(activeRideProvider.future);
        await container.read(captainLiveLocationProvider('captain_ext').future);

        final data = container.read(assignedCaptainLocationProvider).value;
        expect(data, isNotNull, reason: 'Failed for status $st');
        expect(data!['rideStatus'], equals(st));
        expect(data['vehicleType'], equals('bike'));

        container.dispose();
      }
    });
  });
}
