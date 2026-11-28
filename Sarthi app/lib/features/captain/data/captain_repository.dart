import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart' hide Query;
import 'package:firebase_core/firebase_core.dart';
import '../../shared/data/rate_limiter.dart';

class CaptainRepository {
  static const Duration liveLocationMinInterval = Duration(milliseconds: 1000);

  /// Returns true when a live location update should be dispatched without
  /// tripping the 1-second server RTDB rate limit.
  static bool shouldSendLiveLocation(
    DateTime? lastSentAt,
    DateTime now, {
    bool force = false,
  }) {
    if (force || lastSentAt == null) return true;
    return now.difference(lastSentAt) >= liveLocationMinInterval;
  }

  static const Set<String> activeCaptainStatuses = {
    'accepted',
    'arriving',
    'arrived',
    'in_progress',
  };

  /// Validates captain-initiated ride status transitions consistently with
  /// Firestore security rules.
  static bool isValidCaptainTransition(String fromStatus, String toStatus) {
    switch (fromStatus) {
      case 'accepted':
        return toStatus == 'arriving' ||
            toStatus == 'arrived' ||
            toStatus == 'cancelled';
      case 'arriving':
        return toStatus == 'arrived' || toStatus == 'cancelled';
      case 'arrived':
        return toStatus == 'in_progress';
      case 'in_progress':
        return toStatus == 'completed';
      default:
        return false;
    }
  }

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseDatabase _rtdb = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL:
        'https://rapido-app-8745a-default-rtdb.asia-southeast1.firebasedatabase.app',
  );

  Future<T> _withFirestoreRetry<T>(Future<T> Function() operation) async {
    const retryableCodes = {
      'unavailable',
      'aborted',
      'deadline-exceeded',
      'network-request-failed',
    };

    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        return await operation();
      } on FirebaseException catch (error) {
        if (!retryableCodes.contains(error.code) || attempt == 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
      }
    }
    throw StateError('Firestore operation could not be completed.');
  }

  // Listen for rides that are searching for a captain
  Stream<List<Map<String, dynamic>>> streamIncomingRequests(
    String captainId,
  ) async* {
    final userDoc = await _firestore.collection('users').doc(captainId).get();
    final captainVehicleType = userDoc.data()?['vehicleType'] ?? 'bike';

    yield* _firestore
        .collection('ride_requests')
        .where('status', isEqualTo: 'searching')
        .where('vehicleType', isEqualTo: captainVehicleType)
        .snapshots()
        .map((snapshot) {
          final requests = snapshot.docs
              .map((doc) {
                final data = doc.data();
                data['id'] = doc.id;
                return data;
              })
              .where((data) {
                final declinedBy = (data['declinedBy'] as List?) ?? const [];
                if (declinedBy.contains(captainId)) return false;

                final routingQueue = (data['routingQueue'] as List?)?.cast<String>();
                if (routingQueue != null && routingQueue.isNotEmpty) {
                  final currentIndex = data['currentRouteIndex'] as int? ?? 0;
                  
                  // Check if the captain is even in the queue
                  final indexOfCaptain = routingQueue.indexOf(captainId);
                  if (indexOfCaptain == -1) return false;
                  
                  // Sequential dispatch: if the index has not reached this captain yet, don't show it.
                  // (It only shows up for the exact captain at currentIndex, OR if the queue is exhausted, it can fallback to the last captain or all notified captains)
                  if (currentIndex < indexOfCaptain) return false;
                  
                  // We only show it to the currently targeted captain (index == indexOfCaptain)
                  // Or, if the timer exhausted the whole queue (index >= length), we show it to everyone who was notified as a fallback
                  if (currentIndex != indexOfCaptain && currentIndex < routingQueue.length) {
                    return false;
                  }
                }
                
                return true;
              })
              .toList();
          requests.sort((a, b) {
            final aTime = a['createdAt'] as Timestamp?;
            final bTime = b['createdAt'] as Timestamp?;
            return (bTime?.millisecondsSinceEpoch ?? 0).compareTo(
              aTime?.millisecondsSinceEpoch ?? 0,
            );
          });
          return requests;
        });
  }

  // Captain accepts a ride, locking both the ride document and the captain's
  // active-ride slot so one captain cannot accept two rides concurrently.
  Future<void> acceptRide(String rideId, String captainId) async {
    final rideRef = _firestore.collection('ride_requests').doc(rideId);
    final captainRef = _firestore.collection('users').doc(captainId);
    await _withFirestoreRetry(
      () => _firestore.runTransaction((transaction) async {
        final captain = await transaction.get(captainRef);
        if (!captain.exists ||
            captain.data()?['role'] != 'captain' ||
            captain.data()?['verificationStatus'] != 'verified') {
          throw StateError('Only a verified captain can accept rides.');
        }

        final currentRideId = captain.data()?['currentRideId'] as String?;
        if (currentRideId != null &&
            currentRideId.isNotEmpty &&
            currentRideId != rideId) {
          final activeRideSnap = await transaction.get(
            _firestore.collection('ride_requests').doc(currentRideId),
          );
          if (activeRideSnap.exists) {
            final activeData = activeRideSnap.data();
            if (activeData?['assignedCaptainId'] == captainId &&
                activeCaptainStatuses.contains(activeData?['status'])) {
              throw StateError('You already have an active ride in progress.');
            }
          }
        }

        final ride = await transaction.get(rideRef);
        final data = ride.data();

        if (!ride.exists) {
          throw StateError('This ride no longer exists.');
        }

        if (data?['status'] == 'accepted' &&
            data?['assignedCaptainId'] == captainId) {
          // Already accepted by this captain (likely a retry after network drop)
          transaction.update(captainRef, {
            'currentRideId': rideId,
            'onTrip': true,
            'isAvailable': false,
          });
          return;
        }

        if (data?['status'] != 'searching') {
          throw StateError('This ride has already been accepted or cancelled.');
        }

        transaction.update(rideRef, {
          'status': 'accepted',
          'assignedCaptainId': captainId,
          'acceptedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.update(captainRef, {
          'currentRideId': rideId,
          'onTrip': true,
          'isAvailable': false,
        });
      }),
    );
    try {
      await _rtdb.ref().child('live/captains/$captainId/isBusy').set(true);
    } catch (_) {}
  }

  Future<void> rejectRide(String rideId, String captainId) async {
    await _firestore.collection('ride_requests').doc(rideId).update({
      'declinedBy': FieldValue.arrayUnion([captainId]),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // Stream current active ride for captain
  Stream<Map<String, dynamic>?> streamCurrentCaptainRide(String captainId) {
    return _firestore
        .collection('ride_requests')
        .where('assignedCaptainId', isEqualTo: captainId)
        .where(
          'status',
          whereIn: ['accepted', 'arriving', 'arrived', 'in_progress'],
        )
        .snapshots()
        .map((snapshot) {
          if (snapshot.docs.isNotEmpty) {
            final docs = snapshot.docs.toList()
              ..sort((a, b) {
                final aTime = a.data()['updatedAt'] as Timestamp?;
                final bTime = b.data()['updatedAt'] as Timestamp?;
                return (bTime?.millisecondsSinceEpoch ?? 0).compareTo(
                  aTime?.millisecondsSinceEpoch ?? 0,
                );
              });
            final doc = docs.first;
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }
          return null;
        });
  }

  // Broadcast live location to Realtime Database
  final Map<String, String> _cachedVehicleType = {};
  final Map<String, DateTime> _lastLocationSentAt = {};

  Future<void> updateLiveLocation(
    String captainId,
    double lat,
    double lng,
    double heading, {
    String? vehicleType,
    bool force = false,
  }) async {
    final now = DateTime.now();
    if (!shouldSendLiveLocation(
      _lastLocationSentAt[captainId],
      now,
      force: force,
    )) {
      return;
    }

    final liveRef = _rtdb.ref().child('live/captains/$captainId');
    await liveRef.onDisconnect().remove();

    String? vType = vehicleType ?? _cachedVehicleType[captainId];
    if (vType == null) {
      try {
        final doc = await _firestore.collection('users').doc(captainId).get();
        vType = doc.data()?['vehicleType'] as String? ?? 'bike';
        _cachedVehicleType[captainId] = vType;
      } catch (_) {
        vType = 'bike';
      }
    }

    _lastLocationSentAt[captainId] = now;
    await liveRef.update({
      'lat': lat,
      'lng': lng,
      'heading': heading,
      'online': true,
      'vehicleType': vType,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> setAvailability(
    String captainId,
    bool isOnline, {
    double? lat,
    double? lng,
    double heading = 0,
    String? vehicleType,
  }) async {
    final firestoreUpdate = _firestore
        .collection('users')
        .doc(captainId)
        .update({
          'isOnline': isOnline,
          'availabilityUpdatedAt': FieldValue.serverTimestamp(),
        });

    final liveRef = _rtdb.ref().child('live/captains/$captainId');
    Future<void> rtdbUpdate;
    if (!isOnline) {
      _lastLocationSentAt.remove(captainId);
      rtdbUpdate = liveRef.remove();
    } else if (lat != null && lng != null) {
      rtdbUpdate = updateLiveLocation(
        captainId,
        lat,
        lng,
        heading,
        vehicleType: vehicleType,
        force: true,
      );
    } else {
      rtdbUpdate = Future.value();
    }

    await Future.wait([firestoreUpdate, rtdbUpdate]);
  }

  Future<bool> getAvailability(String captainId) async {
    final snapshot = await _firestore.collection('users').doc(captainId).get();
    return snapshot.data()?['isOnline'] == true;
  }

  Future<void> transitionRide({
    required String rideId,
    required String captainId,
    required String fromStatus,
    required String toStatus,
    Map<String, dynamic>? extraData,
  }) async {
    final rideRef = _firestore.collection('ride_requests').doc(rideId);
    final captainRef = _firestore.collection('users').doc(captainId);
    final isTerminal = toStatus == 'completed' || toStatus == 'cancelled';

    await _withFirestoreRetry(
      () => _firestore.runTransaction((transaction) async {
        final rideSnap = await transaction.get(rideRef);
        if (!rideSnap.exists || rideSnap.data() == null) {
          throw StateError('Ride request no longer exists.');
        }

        DocumentSnapshot<Map<String, dynamic>>? captainSnap;
        if (isTerminal) {
          captainSnap = await transaction.get(captainRef);
        }

        final data = rideSnap.data()!;
        if (data['assignedCaptainId'] != captainId) {
          throw StateError('You are not assigned to this ride.');
        }

        final currentStatus = data['status'] as String? ?? '';
        if (currentStatus == toStatus) {
          if (isTerminal &&
              captainSnap != null &&
              captainSnap.exists &&
              (captainSnap.data()?['currentRideId'] == null ||
                  captainSnap.data()?['currentRideId'] == rideId)) {
            transaction.update(captainRef, {
              'onTrip': false,
              'isAvailable': true,
              'currentRideId': FieldValue.delete(),
            });
          }
          return;
        }

        if (currentStatus != fromStatus) {
          throw StateError(
            'Ride status changed to "$currentStatus". Please refresh.',
          );
        }

        if (!isValidCaptainTransition(currentStatus, toStatus)) {
          throw StateError(
            'Cannot transition ride from "$currentStatus" to "$toStatus".',
          );
        }

        final updates = <String, dynamic>{
          'status': toStatus,
          '${toStatus}At': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
        if (extraData != null) {
          updates.addAll(extraData);
        }
        transaction.update(rideRef, updates);

        if (isTerminal &&
            captainSnap != null &&
            captainSnap.exists &&
            (captainSnap.data()?['currentRideId'] == null ||
                captainSnap.data()?['currentRideId'] == rideId)) {
          transaction.update(captainRef, {
            'onTrip': false,
            'isAvailable': true,
            'currentRideId': FieldValue.delete(),
          });
        }
      }),
    );

    if (isTerminal) {
      try {
        await _rtdb.ref().child('live/captains/$captainId/isBusy').set(false);
      } catch (_) {}
    }
  }

  Future<void> verifyOtpAndStartRide({
    required String rideId,
    required String captainId,
    required String enteredOtp,
  }) async {
    final rideRef = _firestore.collection('ride_requests').doc(rideId);
    await _withFirestoreRetry(() async {
      await _firestore.runTransaction((transaction) async {
        final snapshot = await transaction.get(rideRef);
        if (!snapshot.exists) {
          throw StateError('Ride request no longer exists.');
        }
        final data = snapshot.data();
        if (data?['assignedCaptainId'] != captainId) {
          throw StateError('You are not assigned to this ride.');
        }
        if (data?['status'] != 'arrived') {
          throw StateError('Ride must be in arrived status to start.');
        }
        final expectedOtp = data?['otp']?.toString().trim();
        if (expectedOtp == null || expectedOtp != enteredOtp.trim()) {
          throw StateError('Incorrect OTP! Please check with rider.');
        }

        transaction.update(rideRef, {
          'status': 'in_progress',
          'startedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    });
  }

  Future<void> reportRideIssue({
    required String rideId,
    required String captainId,
    required String issue,
  }) async {
    final effectiveUid = FirebaseAuth.instance.currentUser?.uid ?? captainId;
    final issueRef = _firestore
        .collection('ride_requests')
        .doc(rideId)
        .collection('issues')
        .doc();
    await _withFirestoreRetry(
      () => _firestore.runTransaction((transaction) async {
        await RateLimiter.applyInTransaction(
          _firestore,
          transaction,
          effectiveUid,
          RateLimitPolicy.issueReport,
        );
        transaction.set(issueRef, {
          'reportedBy': captainId,
          'reporterRole': 'captain',
          'issue': issue,
          'createdAt': FieldValue.serverTimestamp(),
          'status': 'open',
        });
      }),
    );
  }

  // Fetch paginated completed rides
  Future<Map<String, dynamic>> getPaginatedTrips(
    String captainId,
    DateTime startDate,
    DateTime endDate, {
    DocumentSnapshot? startAfter,
    int limit = 10,
  }) async {
    Query query = _firestore
        .collection('ride_requests')
        .where('assignedCaptainId', isEqualTo: captainId)
        .where('status', isEqualTo: 'completed')
        .where('updatedAt', isGreaterThanOrEqualTo: startDate)
        .where('updatedAt', isLessThanOrEqualTo: endDate)
        .orderBy('updatedAt', descending: true)
        .limit(limit);

    if (startAfter != null) {
      query = query.startAfterDocument(startAfter);
    }

    final snapshot = await query.get();

    final trips = snapshot.docs.map((doc) {
      final data = doc.data() as Map<String, dynamic>;
      data['id'] = doc.id;
      return data;
    }).toList();

    return {
      'trips': trips,
      'lastDocument': snapshot.docs.isNotEmpty ? snapshot.docs.last : null,
      'hasMore': snapshot.docs.length == limit,
    };
  }

  // Get aggregated statistics for a time period
  Future<Map<String, dynamic>> getTripAggregations(
    String captainId,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final query = _firestore
        .collection('ride_requests')
        .where('assignedCaptainId', isEqualTo: captainId)
        .where('status', isEqualTo: 'completed')
        .where('updatedAt', isGreaterThanOrEqualTo: startDate)
        .where('updatedAt', isLessThanOrEqualTo: endDate)
        .orderBy('updatedAt', descending: true);

    final snapshot = await query.get();

    int count = snapshot.docs.length;
    double totalIncome = 0.0;
    double totalDistance = 0.0;

    for (var doc in snapshot.docs) {
      final data = doc.data();
      totalIncome += (data['fareEstimate'] as num?)?.toDouble() ?? 0.0;
      totalDistance += (data['distanceMeters'] as num?)?.toDouble() ?? 0.0;
    }

    return {
      'count': count,
      'totalIncome': totalIncome,
      'totalDistance': totalDistance,
    };
  }

  // Submit a rating for a captain with atomic duplicate-rating prevention
  // keyed by rideId when provided.
  Future<void> rateCaptain(
    String captainId,
    int stars, {
    String? userId,
    String? rideId,
    String? comment,
    String? riderName,
    String? captainName,
  }) async {
    if (stars < 1 || stars > 5) {
      throw ArgumentError.value(stars, 'stars', 'Rating must be between 1 and 5.');
    }

    final captainRef = _firestore.collection('users').doc(captainId);
    final effectiveUid = userId ?? FirebaseAuth.instance.currentUser?.uid;
    String resolvedCaptainName = captainName ?? '';
    String resolvedRiderName = riderName ?? '';

    if (effectiveUid != null && resolvedRiderName.isEmpty) {
      try {
        final userDoc =
            await _firestore.collection('users').doc(effectiveUid).get();
        if (userDoc.exists && userDoc.data() != null) {
          resolvedRiderName = (userDoc.data()!['name'] as String?) ?? 'Rider';
        }
      } catch (_) {}
    }

    final hasRideLock = rideId != null && rideId.isNotEmpty;
    final reviewRef = hasRideLock
        ? _firestore.collection('reviews').doc(rideId)
        : (effectiveUid != null
            ? _firestore.collection('reviews').doc()
            : null);
    final rateLimitRef = effectiveUid != null
        ? RateLimiter.docRef(_firestore, effectiveUid)
        : null;

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(captainRef);
      if (!snapshot.exists) {
        throw StateError('Captain not found.');
      }

      if (hasRideLock && reviewRef != null) {
        final existingReview = await transaction.get(reviewRef);
        if (existingReview.exists) {
          throw StateError('This ride has already been rated.');
        }
      }

      DocumentSnapshot<Map<String, dynamic>>? rateLimitSnap;
      if (reviewRef != null && rateLimitRef != null) {
        rateLimitSnap = await transaction.get(rateLimitRef);
      }

      final data = snapshot.data()!;
      if (resolvedCaptainName.isEmpty) {
        resolvedCaptainName = (data['name'] as String?) ?? 'Captain';
      }
      final currentScore = (data['ratingScore'] as num?) ?? 0;
      final currentCount = (data['ratingCount'] as int?) ?? 0;

      transaction.update(captainRef, {
        'ratingScore': currentScore + stars,
        'ratingCount': currentCount + 1,
      });

      if (reviewRef != null &&
          effectiveUid != null &&
          rateLimitRef != null &&
          rateLimitSnap != null) {
        RateLimiter.stageInTransaction(
          transaction,
          rateLimitRef,
          rateLimitSnap,
          RateLimitPolicy.reviewSubmit,
        );
        transaction.set(reviewRef, {
          'captainId': captainId,
          'userId': effectiveUid,
          'rideId': rideId,
          'rating': stars,
          'comment': comment ?? '',
          'riderName':
              resolvedRiderName.isNotEmpty ? resolvedRiderName : 'Rider',
          'captainName':
              resolvedCaptainName.isNotEmpty ? resolvedCaptainName : 'Captain',
          'status': 'active',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }
}
