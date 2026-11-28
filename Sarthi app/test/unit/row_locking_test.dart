import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_app/features/admin/data/admin_repository.dart';
import 'package:sarthi_app/features/captain/data/captain_repository.dart';
import 'package:sarthi_app/features/user/rides/data/ride_repository.dart';

void main() {
  group('Row Locking & Concurrency Validation Tests', () {
    group('RideRepository.canTransitionTo', () {
      test('allows user cancellation only in cancellable statuses', () {
        expect(RideRepository.canTransitionTo('searching', 'cancelled'), isTrue);
        expect(RideRepository.canTransitionTo('pending', 'cancelled'), isTrue);
        expect(RideRepository.canTransitionTo('accepted', 'cancelled'), isTrue);
        expect(RideRepository.canTransitionTo('arriving', 'cancelled'), isTrue);

        expect(RideRepository.canTransitionTo('arrived', 'cancelled'), isFalse);
        expect(RideRepository.canTransitionTo('in_progress', 'cancelled'), isFalse);
        expect(RideRepository.canTransitionTo('completed', 'cancelled'), isFalse);
      });

      test('system timeout can only cancel rides still in searching status', () {
        expect(
          RideRepository.canTransitionTo(
            'searching',
            'cancelled',
            isSystem: true,
          ),
          isTrue,
        );
        expect(
          RideRepository.canTransitionTo(
            'accepted',
            'cancelled',
            isSystem: true,
          ),
          isFalse,
        );
        expect(
          RideRepository.canTransitionTo(
            'in_progress',
            'cancelled',
            isSystem: true,
          ),
          isFalse,
        );
      });

      test('is idempotent when currentStatus equals newStatus', () {
        expect(RideRepository.canTransitionTo('cancelled', 'cancelled'), isTrue);
        expect(RideRepository.canTransitionTo('completed', 'completed'), isTrue);
      });
    });

    group('CaptainRepository.isValidCaptainTransition', () {
      test('permits valid forward lifecycle transitions', () {
        expect(CaptainRepository.isValidCaptainTransition('accepted', 'arriving'), isTrue);
        expect(CaptainRepository.isValidCaptainTransition('accepted', 'arrived'), isTrue);
        expect(CaptainRepository.isValidCaptainTransition('accepted', 'cancelled'), isTrue);
        expect(CaptainRepository.isValidCaptainTransition('arriving', 'arrived'), isTrue);
        expect(CaptainRepository.isValidCaptainTransition('arriving', 'cancelled'), isTrue);
        expect(CaptainRepository.isValidCaptainTransition('arrived', 'in_progress'), isTrue);
        expect(CaptainRepository.isValidCaptainTransition('in_progress', 'completed'), isTrue);
      });

      test('blocks invalid or terminal transitions', () {
        expect(CaptainRepository.isValidCaptainTransition('searching', 'completed'), isFalse);
        expect(CaptainRepository.isValidCaptainTransition('accepted', 'completed'), isFalse);
        expect(CaptainRepository.isValidCaptainTransition('arrived', 'cancelled'), isFalse);
        expect(CaptainRepository.isValidCaptainTransition('in_progress', 'cancelled'), isFalse);
        expect(CaptainRepository.isValidCaptainTransition('completed', 'cancelled'), isFalse);
        expect(CaptainRepository.isValidCaptainTransition('cancelled', 'accepted'), isFalse);
      });
    });

    group('AdminRepository.resolveNextPricingVersion', () {
      test('increments version when expectedVersion matches currentVersion', () {
        expect(
          AdminRepository.resolveNextPricingVersion(
            currentVersion: 3,
            expectedVersion: 3,
          ),
          4,
        );
        expect(
          AdminRepository.resolveNextPricingVersion(currentVersion: 0),
          1,
        );
      });

      test('throws StateError when concurrent edit bumped currentVersion', () {
        expect(
          () => AdminRepository.resolveNextPricingVersion(
            currentVersion: 4,
            expectedVersion: 3,
          ),
          throwsStateError,
        );
      });
    });

    group('AdminRepository.validateSettlementRide', () {
      test('accepts completed, unsettled ride assigned to expected captain', () {
        expect(
          () => AdminRepository.validateSettlementRide(
            {
              'assignedCaptainId': 'cap_1',
              'status': 'completed',
              'isSettled': false,
            },
            rideId: 'ride_1',
            expectedCaptainId: 'cap_1',
          ),
          returnsNormally,
        );
      });

      test('rejects already-settled ride to prevent double payout', () {
        expect(
          () => AdminRepository.validateSettlementRide(
            {
              'assignedCaptainId': 'cap_1',
              'status': 'completed',
              'isSettled': true,
            },
            rideId: 'ride_1',
            expectedCaptainId: 'cap_1',
          ),
          throwsStateError,
        );
      });

      test('rejects non-completed or mismatched captain ride', () {
        expect(
          () => AdminRepository.validateSettlementRide(
            {
              'assignedCaptainId': 'cap_2',
              'status': 'completed',
              'isSettled': false,
            },
            rideId: 'ride_1',
            expectedCaptainId: 'cap_1',
          ),
          throwsStateError,
        );
        expect(
          () => AdminRepository.validateSettlementRide(
            {
              'assignedCaptainId': 'cap_1',
              'status': 'cancelled',
              'isSettled': false,
            },
            rideId: 'ride_1',
            expectedCaptainId: 'cap_1',
          ),
          throwsStateError,
        );
        expect(
          () => AdminRepository.validateSettlementRide(
            null,
            rideId: 'ride_1',
            expectedCaptainId: 'cap_1',
          ),
          throwsStateError,
        );
      });
    });
  });
}
