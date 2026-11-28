import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_app/features/captain/data/captain_repository.dart';
import 'package:sarthi_app/features/shared/data/rate_limiter.dart';

void main() {
  group('RateLimiter.buildNextSlotUpdate', () {
    test('initializes fresh slot with count 1 and server timestamp', () {
      final now = DateTime.utc(2026, 11, 28, 12, 0, 0);
      final update = RateLimiter.buildNextSlotUpdate(
        null,
        RateLimitPolicy.rideRequest,
        now: now,
        serverTimestampValue: 'SERVER_TS',
      );

      expect(update, {
        'lastRideAt': 'SERVER_TS',
        'rideWindowStart': 'SERVER_TS',
        'rideWindowCount': 1,
      });
    });

    test('blocks rapid request inside cooldown period', () {
      final lastAt = DateTime.utc(2026, 11, 28, 12, 0, 0);
      final tooSoon = DateTime.utc(2026, 11, 28, 12, 0, 10);

      expect(
        () => RateLimiter.buildNextSlotUpdate(
          {
            'lastRideAt': Timestamp.fromDate(lastAt),
            'rideWindowStart': Timestamp.fromDate(lastAt),
            'rideWindowCount': 1,
          },
          RateLimitPolicy.rideRequest,
          now: tooSoon,
          serverTimestampValue: 'SERVER_TS',
        ),
        throwsStateError,
      );
    });

    test('increments window count after cooldown within same hour', () {
      final winStart = DateTime.utc(2026, 11, 28, 12, 0, 0);
      final lastAt = DateTime.utc(2026, 11, 28, 12, 10, 0);
      final later = DateTime.utc(2026, 11, 28, 12, 11, 0);
      final winStartTs = Timestamp.fromDate(winStart);

      final update = RateLimiter.buildNextSlotUpdate(
        {
          'lastTicketAt': Timestamp.fromDate(lastAt),
          'ticketWindowStart': winStartTs,
          'ticketWindowCount': 3,
        },
        RateLimitPolicy.supportTicket,
        now: later,
        serverTimestampValue: 'SERVER_TS',
      );

      expect(update['lastTicketAt'], 'SERVER_TS');
      expect(update['ticketWindowStart'], winStartTs);
      expect(update['ticketWindowCount'], 4);
    });

    test('rejects requests exceeding maxPerHour within active window', () {
      final winStart = DateTime.utc(2026, 11, 28, 12, 0, 0);
      final lastAt = DateTime.utc(2026, 11, 28, 12, 20, 0);
      final nextTry = DateTime.utc(2026, 11, 28, 12, 25, 0);

      expect(
        () => RateLimiter.buildNextSlotUpdate(
          {
            'lastTicketAt': Timestamp.fromDate(lastAt),
            'ticketWindowStart': Timestamp.fromDate(winStart),
            'ticketWindowCount': 5,
          },
          RateLimitPolicy.supportTicket,
          now: nextTry,
          serverTimestampValue: 'SERVER_TS',
        ),
        throwsStateError,
      );
    });

    test('resets window after 1 hour plus safety buffer elapses', () {
      final winStart = DateTime.utc(2026, 11, 28, 12, 0, 0);
      final afterHour = DateTime.utc(2026, 11, 28, 13, 0, 10);

      final update = RateLimiter.buildNextSlotUpdate(
        {
          'lastTicketAt': Timestamp.fromDate(winStart),
          'ticketWindowStart': Timestamp.fromDate(winStart),
          'ticketWindowCount': 5,
        },
        RateLimitPolicy.supportTicket,
        now: afterHour,
        serverTimestampValue: 'SERVER_TS',
      );

      expect(update, {
        'lastTicketAt': 'SERVER_TS',
        'ticketWindowStart': 'SERVER_TS',
        'ticketWindowCount': 1,
      });
    });

    test('defers to server rule if client clock lags behind server timestamp', () {
      final serverTime = DateTime.utc(2026, 11, 28, 12, 5, 0);
      final laggedClientTime = DateTime.utc(2026, 11, 28, 12, 4, 30);

      final update = RateLimiter.buildNextSlotUpdate(
        {
          'lastEmergencyAt': Timestamp.fromDate(serverTime),
          'emergencyWindowStart': Timestamp.fromDate(serverTime),
          'emergencyWindowCount': 1,
        },
        RateLimitPolicy.emergencyAlert,
        now: laggedClientTime,
        serverTimestampValue: 'SERVER_TS',
      );

      expect(update['emergencyWindowCount'], 2);
      expect(update['lastEmergencyAt'], 'SERVER_TS');
    });

    test('different policies use independent fields without overlap', () {
      final atFields = [
        RateLimitPolicy.rideRequest.atField,
        RateLimitPolicy.supportTicket.atField,
        RateLimitPolicy.emergencyAlert.atField,
        RateLimitPolicy.reviewSubmit.atField,
        RateLimitPolicy.issueReport.atField,
      ];
      expect(atFields.toSet().length, 5);
    });
  });

  group('CaptainRepository.shouldSendLiveLocation', () {
    test('throttles updates faster than 1000ms unless forced', () {
      final t0 = DateTime.utc(2026, 11, 28, 12, 0, 0, 0);
      final t500 = DateTime.utc(2026, 11, 28, 12, 0, 0, 500);
      final t1000 = DateTime.utc(2026, 11, 28, 12, 0, 1, 0);

      expect(CaptainRepository.shouldSendLiveLocation(null, t0), isTrue);
      expect(CaptainRepository.shouldSendLiveLocation(t0, t500), isFalse);
      expect(
        CaptainRepository.shouldSendLiveLocation(t0, t500, force: true),
        isTrue,
      );
      expect(CaptainRepository.shouldSendLiveLocation(t0, t1000), isTrue);
    });
  });
}
