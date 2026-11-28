import 'package:cloud_firestore/cloud_firestore.dart';

/// Describes per-user server-enforced rate-limit constraints matching
/// `firestore.rules` (`rate_limits/{uid}`).
class RateLimitPolicy {
  final String actionLabel;
  final String atField;
  final String windowStartField;
  final String windowCountField;
  final Duration cooldown;
  final int maxPerHour;

  const RateLimitPolicy({
    required this.actionLabel,
    required this.atField,
    required this.windowStartField,
    required this.windowCountField,
    required this.cooldown,
    required this.maxPerHour,
  });

  static const rideRequest = RateLimitPolicy(
    actionLabel: 'ride request',
    atField: 'lastRideAt',
    windowStartField: 'rideWindowStart',
    windowCountField: 'rideWindowCount',
    cooldown: Duration(seconds: 15),
    maxPerHour: 15,
  );

  static const supportTicket = RateLimitPolicy(
    actionLabel: 'support ticket',
    atField: 'lastTicketAt',
    windowStartField: 'ticketWindowStart',
    windowCountField: 'ticketWindowCount',
    cooldown: Duration(seconds: 60),
    maxPerHour: 5,
  );

  static const emergencyAlert = RateLimitPolicy(
    actionLabel: 'emergency alert',
    atField: 'lastEmergencyAt',
    windowStartField: 'emergencyWindowStart',
    windowCountField: 'emergencyWindowCount',
    cooldown: Duration(seconds: 15),
    maxPerHour: 10,
  );

  static const reviewSubmit = RateLimitPolicy(
    actionLabel: 'review',
    atField: 'lastReviewAt',
    windowStartField: 'reviewWindowStart',
    windowCountField: 'reviewWindowCount',
    cooldown: Duration(seconds: 10),
    maxPerHour: 15,
  );

  static const issueReport = RateLimitPolicy(
    actionLabel: 'ride issue report',
    atField: 'lastIssueAt',
    windowStartField: 'issueWindowStart',
    windowCountField: 'issueWindowCount',
    cooldown: Duration(seconds: 30),
    maxPerHour: 10,
  );
}

/// Validates local cooldown/quota state and builds atomic `rate_limits/{uid}`
/// transaction updates synchronized with `FieldValue.serverTimestamp()`.
class RateLimiter {
  static const Duration _windowDuration = Duration(hours: 1);
  // Extra 5s margin prevents starting a new window right before server clock
  // reaches +1h when device clocks drift slightly fast.
  static const Duration _windowSafetyBuffer = Duration(seconds: 5);

  static DocumentReference<Map<String, dynamic>> docRef(
    FirebaseFirestore firestore,
    String uid,
  ) {
    return firestore.collection('rate_limits').doc(uid);
  }

  /// Pure computation of the next rate-limit slot values. Throws [StateError]
  /// when the user is still inside the cooldown or hourly cap.
  static Map<String, dynamic> buildNextSlotUpdate(
    Map<String, dynamic>? existingData,
    RateLimitPolicy policy, {
    DateTime? now,
    dynamic serverTimestampValue,
  }) {
    final currentTime = (now ?? DateTime.now()).toUtc();
    final serverTs = serverTimestampValue ?? FieldValue.serverTimestamp();
    final lastAt = _parseDateTime(existingData?[policy.atField]);

    if (lastAt != null) {
      final sinceLast = currentTime.difference(lastAt);
      if (sinceLast >= Duration.zero && sinceLast < policy.cooldown) {
        final remaining = (policy.cooldown - sinceLast).inSeconds.clamp(
          1,
          policy.cooldown.inSeconds,
        );
        throw StateError(
          'Please wait ${remaining}s before sending another ${policy.actionLabel}.',
        );
      }
    }

    final windowStartRaw = existingData?[policy.windowStartField];
    final windowStart = _parseDateTime(windowStartRaw);
    final rawCount = existingData?[policy.windowCountField];
    final currentCount = rawCount is int ? rawCount : 0;

    final hasValidWindow = windowStart != null && currentCount > 0;
    final windowElapsed =
        !hasValidWindow ||
        currentTime.difference(windowStart) >=
            (_windowDuration + _windowSafetyBuffer);

    if (windowElapsed) {
      return {
        policy.atField: serverTs,
        policy.windowStartField: serverTs,
        policy.windowCountField: 1,
      };
    }

    final nextCount = currentCount + 1;
    if (nextCount > policy.maxPerHour) {
      throw StateError(
        'Hourly limit reached (max ${policy.maxPerHour} ${policy.actionLabel}s per hour). Please try again later.',
      );
    }

    return {
      policy.atField: serverTs,
      policy.windowStartField: windowStartRaw,
      policy.windowCountField: nextCount,
    };
  }

  /// Reads and atomically stages the rate-limit slot update on [transaction].
  static Future<void> applyInTransaction(
    FirebaseFirestore firestore,
    Transaction transaction,
    String uid,
    RateLimitPolicy policy,
  ) async {
    final ref = docRef(firestore, uid);
    final snap = await transaction.get(ref);
    final update = buildNextSlotUpdate(snap.data(), policy);
    transaction.set(ref, update, SetOptions(merge: true));
  }

  /// Stages the rate-limit slot update using an already-fetched [snapshot]
  /// so multi-read transactions keep all `transaction.get` calls before writes.
  static void stageInTransaction(
    Transaction transaction,
    DocumentReference<Map<String, dynamic>> ref,
    DocumentSnapshot<Map<String, dynamic>> snapshot,
    RateLimitPolicy policy,
  ) {
    final update = buildNextSlotUpdate(snapshot.data(), policy);
    transaction.set(ref, update, SetOptions(merge: true));
  }

  static DateTime? _parseDateTime(dynamic raw) {
    if (raw is Timestamp) return raw.toDate().toUtc();
    if (raw is DateTime) return raw.toUtc();
    return null;
  }
}
