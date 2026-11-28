import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart' hide Query, Transaction;
import '../../shared/auth/domain/app_user.dart';

class AdminRepository {
  static const int maxRidesPerSettlementTx = 450;

  /// Enforces optimistic locking on fare rules by checking [expectedVersion]
  /// against the persisted [currentVersion] inside a transaction.
  static int resolveNextPricingVersion({
    required int currentVersion,
    int? expectedVersion,
  }) {
    if (expectedVersion != null && currentVersion != expectedVersion) {
      throw StateError(
        'Pricing rules were modified by another admin (version $currentVersion). Please reload before saving.',
      );
    }
    return currentVersion + 1;
  }

  /// Validates that a ride document can be settled for [expectedCaptainId]
  /// and has not already been paid out.
  static void validateSettlementRide(
    Map<String, dynamic>? rideData, {
    required String rideId,
    required String expectedCaptainId,
  }) {
    if (rideData == null) {
      throw StateError('Ride $rideId no longer exists.');
    }
    final assignedCaptainId =
        (rideData['assignedCaptainId'] ?? rideData['captainId'])?.toString();
    if (assignedCaptainId != expectedCaptainId) {
      throw StateError('Ride $rideId does not belong to captain $expectedCaptainId.');
    }
    if (rideData['status'] != 'completed') {
      throw StateError('Ride $rideId is not in completed status.');
    }
    if (rideData['isSettled'] == true) {
      throw StateError('One or more rides have already been settled.');
    }
  }

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  late final FirebaseDatabase _rtdb = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL:
        'https://rapido-app-8745a-default-rtdb.asia-southeast1.firebasedatabase.app',
  );

  Stream<List<AppUser>> streamAllUsers() {
    return _firestore.collection('users').snapshots().map((snapshot) {
      return snapshot.docs
          .map((doc) => AppUser.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  Stream<List<Map<String, dynamic>>> streamAllRides() {
    return _firestore
        .collection('ride_requests')
        .orderBy('createdAt', descending: true)
        .limit(500)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();
        });
  }

  Stream<Map<String, dynamic>?> streamFareRules(String vehicleType) {
    return _firestore
        .collection('fare_rules')
        .doc('${vehicleType}_default')
        .snapshots()
        .map((doc) {
          if (doc.exists) {
            return doc.data();
          }
          return null;
        });
  }

  Future<Map<String, dynamic>> getFareRules(String vehicleType) async {
    final doc = await _firestore
        .collection('fare_rules')
        .doc('${vehicleType}_default')
        .get();
    if (doc.exists && doc.data() != null) {
      final d = doc.data()!;
      return {
        'baseFare': d['baseFare']?.toDouble() ?? 15.0,
        'includedDistance': d['includedDistance']?.toDouble() ?? 3.0,
        'perKmFare': d['perKm']?.toDouble() ?? 5.0,
        'perMinuteFare': d['perMin']?.toDouble() ?? 1.0,
        'minimumFare': d['minimumFare']?.toDouble() ?? 15.0,
        'freeWaitingTime': d['freeWaitingTime']?.toDouble() ?? 3.0,
        'waitingChargePerMin': d['waitingChargePerMin']?.toDouble() ?? 1.0,
        'dynamicPricingEnabled': d['dynamicPricingEnabled'] ?? false,
        'surgeMultiplier': d['surgeMultiplier']?.toDouble() ?? 1.0,
        'surgeReason': d['surgeReason'] ?? '',
        'surgeStartTime': (d['surgeStartTime'] as Timestamp?)?.toDate(),
        'surgeEndTime': (d['surgeEndTime'] as Timestamp?)?.toDate(),
      };
    }
    return {
      'baseFare': 15.0,
      'includedDistance': 3.0,
      'perKmFare': 5.0,
      'perMinuteFare': 1.0,
      'minimumFare': 15.0,
      'freeWaitingTime': 3.0,
      'waitingChargePerMin': 1.0,
      'dynamicPricingEnabled': false,
      'surgeMultiplier': 1.0,
      'surgeReason': '',
      'surgeStartTime': null,
      'surgeEndTime': null,
    };
  }

  Future<void> updateUserRole(String uid, String role) async {
    if (!const {'user', 'captain', 'admin'}.contains(role)) {
      throw ArgumentError.value(role, 'role');
    }
    if (_auth.currentUser?.uid == uid && role != 'admin') {
      throw StateError('You cannot remove your own admin access.');
    }
    await _firestore.collection('users').doc(uid).update({'role': role});
    await _writeAudit('user_role_changed', uid, {'role': role});
  }

  Future<void> updateCaptainVerification(
    String uid,
    String status, {
    String? rejectionReason,
  }) async {
    if (!const {'verified', 'rejected'}.contains(status)) {
      throw ArgumentError.value(status, 'status');
    }
    await _firestore.collection('users').doc(uid).update({
      'verificationStatus': status,
      'verificationUpdatedAt': FieldValue.serverTimestamp(),
      if (rejectionReason != null && rejectionReason.isNotEmpty)
        'rejectionReason': rejectionReason,
    });
    await _writeAudit('captain_verification_changed', uid, {
      'status': status,
      if (rejectionReason != null && rejectionReason.isNotEmpty)
        'rejectionReason': rejectionReason,
    });
  }

  Future<void> updateFareRules(
    String vehicleType,
    double baseFare,
    double includedDistanceKm,
    double perKm,
    double perMin,
    double minimumFare,
    double freeWaitingMinutes,
    double waitingPerMin,
    bool surgeEnabled,
    double surgeMultiplier,
    String? surgeReason,
    DateTime? surgeStartAt,
    DateTime? surgeEndAt, {
    int? expectedVersion,
  }) async {
    final fareRef =
        _firestore.collection('fare_rules').doc('${vehicleType}_default');
    final pricingRef = _firestore.collection('pricing').doc(vehicleType);

    await _firestore.runTransaction((transaction) async {
      final fareSnap = await transaction.get(fareRef);
      final currentVersion = fareSnap.exists
          ? ((fareSnap.data()?['pricingVersion'] as num?)?.toInt() ?? 0)
          : 0;
      final nextVersion = resolveNextPricingVersion(
        currentVersion: currentVersion,
        expectedVersion: expectedVersion,
      );

      final payload = {
        'baseFare': baseFare,
        'base': baseFare,
        'includedDistanceKm': includedDistanceKm,
        'includedDistance': includedDistanceKm,
        'perKm': perKm,
        'perKmFare': perKm,
        'perMin': perMin,
        'perMinuteFare': perMin,
        'minimumFare': minimumFare,
        'freeWaitingMinutes': freeWaitingMinutes,
        'freeWaitingTime': freeWaitingMinutes,
        'waitingPerMin': waitingPerMin,
        'waitingChargePerMin': waitingPerMin,
        'surgeEnabled': surgeEnabled,
        'dynamicPricingEnabled': surgeEnabled,
        'surgeMultiplier': surgeMultiplier,
        'surgeReason': surgeReason,
        'surgeStartAt': surgeStartAt != null
            ? Timestamp.fromDate(surgeStartAt)
            : null,
        'surgeEndAt': surgeEndAt != null ? Timestamp.fromDate(surgeEndAt) : null,
        'pricingVersion': nextVersion,
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': _auth.currentUser?.uid ?? 'unknown',
      };

      transaction.set(fareRef, payload, SetOptions(merge: true));
      // Dual-write to pricing collection for backward compatibility
      transaction.set(pricingRef, payload, SetOptions(merge: true));

      final auditPayload = Map<String, dynamic>.from(payload)
        ..remove('updatedAt');
      _setAuditInTransaction(
        transaction,
        'fare_rules_changed',
        '${vehicleType}_default',
        auditPayload,
      );
    });
  }

  Future<void> settleCaptainPayout(
    String captainId,
    List<String> rideIds,
    double amount, {
    String? captainName,
  }) async {
    final uniqueRideIds = rideIds.toSet().toList();
    if (uniqueRideIds.isEmpty) {
      throw ArgumentError.value(
        rideIds,
        'rideIds',
        'At least one ride is required for payout settlement.',
      );
    }

    for (var i = 0; i < uniqueRideIds.length; i += maxRidesPerSettlementTx) {
      final chunk = uniqueRideIds.sublist(
        i,
        i + maxRidesPerSettlementTx > uniqueRideIds.length
            ? uniqueRideIds.length
            : i + maxRidesPerSettlementTx,
      );
      final chunkAmount = uniqueRideIds.length == chunk.length
          ? amount
          : amount * (chunk.length / uniqueRideIds.length);

      await _firestore.runTransaction((transaction) async {
        final rideRefs = chunk
            .map((id) => _firestore.collection('ride_requests').doc(id))
            .toList();

        // Firestore transactions require all reads before any writes.
        final rideSnaps = <DocumentSnapshot<Map<String, dynamic>>>[];
        for (final ref in rideRefs) {
          rideSnaps.add(await transaction.get(ref));
        }

        for (final snap in rideSnaps) {
          validateSettlementRide(
            snap.data(),
            rideId: snap.id,
            expectedCaptainId: captainId,
          );
        }

        final payoutRef = _firestore.collection('payout_history').doc();
        final legacyPayoutRef =
            _firestore.collection('payouts').doc(payoutRef.id);

        for (final ref in rideRefs) {
          transaction.update(ref, {
            'isSettled': true,
            'payoutId': payoutRef.id,
            'settledAt': FieldValue.serverTimestamp(),
          });
        }

        final payoutPayload = {
          'captainId': captainId,
          if (captainName != null && captainName.isNotEmpty)
            'captainName': captainName,
          'amount': chunkAmount,
          'rideIds': chunk,
          'rideCount': chunk.length,
          'status': 'completed',
          'settledAt': FieldValue.serverTimestamp(),
          'createdAt': FieldValue.serverTimestamp(),
          'settledBy': _auth.currentUser?.uid,
        };

        transaction.set(payoutRef, payoutPayload);
        // Dual-write to legacy payouts collection for backward compatibility
        transaction.set(legacyPayoutRef, payoutPayload);

        _setAuditInTransaction(transaction, 'payout_settled', captainId, {
          if (captainName != null && captainName.isNotEmpty)
            'captainName': captainName,
          'payoutId': payoutRef.id,
          'amount': chunkAmount,
          'ridesCount': chunk.length,
        });
      });
    }
  }

  Future<void> forceCancelRide(
    String rideId, {
    required String reason,
    required String previousStatus,
    String? userId,
    String? captainId,
  }) async {
    final rideRef = _firestore.collection('ride_requests').doc(rideId);

    final releasedCaptainId = await _firestore.runTransaction<String?>((
      transaction,
    ) async {
      final rideSnap = await transaction.get(rideRef);
      if (!rideSnap.exists || rideSnap.data() == null) {
        throw StateError('Ride $rideId not found.');
      }

      final rideData = rideSnap.data()!;
      final currentStatus = rideData['status'] as String? ?? '';
      if (currentStatus == 'completed' || currentStatus == 'cancelled') {
        throw StateError(
          'Ride cannot be force-cancelled because it is already $currentStatus.',
        );
      }

      final resolvedCaptainId = (captainId != null && captainId.isNotEmpty)
          ? captainId
          : (rideData['assignedCaptainId'] ?? rideData['captainId'])
              ?.toString();
      final resolvedUserId = (userId != null && userId.isNotEmpty)
          ? userId
          : rideData['userId']?.toString();

      DocumentReference<Map<String, dynamic>>? captainRef;
      DocumentSnapshot<Map<String, dynamic>>? captainSnap;
      if (resolvedCaptainId != null && resolvedCaptainId.isNotEmpty) {
        captainRef = _firestore.collection('users').doc(resolvedCaptainId);
        captainSnap = await transaction.get(captainRef);
      }

      DocumentReference<Map<String, dynamic>>? userRef;
      DocumentSnapshot<Map<String, dynamic>>? userSnap;
      if (resolvedUserId != null && resolvedUserId.isNotEmpty) {
        userRef = _firestore.collection('users').doc(resolvedUserId);
        userSnap = await transaction.get(userRef);
      }

      transaction.update(rideRef, {
        'status': 'cancelled',
        'cancelReason': reason,
        'cancelledBy': 'admin',
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      if (captainRef != null &&
          captainSnap != null &&
          captainSnap.exists &&
          (captainSnap.data()?['currentRideId'] == null ||
              captainSnap.data()?['currentRideId'] == rideId)) {
        transaction.update(captainRef, {
          'onTrip': false,
          'isAvailable': true,
          'currentRideId': FieldValue.delete(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }

      if (userRef != null &&
          userSnap != null &&
          userSnap.exists &&
          userSnap.data()?['activeRideId'] == rideId) {
        transaction.update(userRef, {'activeRideId': FieldValue.delete()});
      }

      _setAuditInTransaction(transaction, 'ride_force_cancelled', rideId, {
        'reason': reason,
        'previousStatus': currentStatus,
        'userId': resolvedUserId,
        'captainId': resolvedCaptainId,
      });

      return resolvedCaptainId;
    });

    if (releasedCaptainId != null && releasedCaptainId.isNotEmpty) {
      try {
        await _rtdb
            .ref()
            .child('live/captains/$releasedCaptainId/isBusy')
            .set(false);
      } catch (_) {}
    }
  }

  Stream<List<Map<String, dynamic>>> streamPayoutHistory() {
    late StreamController<List<Map<String, dynamic>>> controller;
    StreamSubscription? subHistory;
    StreamSubscription? subLegacy;

    List<Map<String, dynamic>> historyDocs = [];
    List<Map<String, dynamic>> legacyDocs = [];

    void emitMerged() {
      final Map<String, Map<String, dynamic>> merged = {};

      for (final doc in historyDocs) {
        merged[doc['id']] = doc;
      }

      for (final doc in legacyDocs) {
        final id = doc['id'];
        if (!merged.containsKey(id)) {
          final duplicate = merged.values.any((m) =>
              m['captainId'] == doc['captainId'] &&
              m['amount'] == doc['amount']);
          if (!duplicate) {
            merged[id] = doc;
          }
        }
      }

      final list = merged.values.toList();
      list.sort((a, b) {
        final DateTime dateA = (a['settledAt'] as Timestamp?)?.toDate() ??
            (a['createdAt'] as Timestamp?)?.toDate() ??
            DateTime(1970);
        final DateTime dateB = (b['settledAt'] as Timestamp?)?.toDate() ??
            (b['createdAt'] as Timestamp?)?.toDate() ??
            DateTime(1970);
        return dateB.compareTo(dateA);
      });

      if (!controller.isClosed) {
        controller.add(list);
      }
    }

    controller = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        subHistory = _firestore
            .collection('payout_history')
            .snapshots()
            .listen((snap) {
          historyDocs = snap.docs.map((d) {
            final data = d.data();
            data['id'] = d.id;
            return data;
          }).toList();
          emitMerged();
        }, onError: (e) {
          if (!controller.isClosed) controller.addError(e);
        });

        subLegacy = _firestore
            .collection('payouts')
            .snapshots()
            .listen((snap) {
          legacyDocs = snap.docs.map((d) {
            final data = d.data();
            data['id'] = d.id;
            return data;
          }).toList();
          emitMerged();
        }, onError: (_) {
          // Ignore if legacy read fails
        });
      },
      onCancel: () {
        subHistory?.cancel();
        subLegacy?.cancel();
      },
    );

    return controller.stream;
  }

  Stream<List<Map<String, dynamic>>> streamOffers() {
    return _firestore
        .collection('offers')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();
        });
  }

  Future<void> createOffer(Map<String, dynamic> offerData) async {
    offerData['createdAt'] = FieldValue.serverTimestamp();
    offerData['createdBy'] = _auth.currentUser?.uid;
    if (!offerData.containsKey('status')) offerData['status'] = 'published';
    if (!offerData.containsKey('isActive')) {
      offerData['isActive'] = (offerData['status'] == 'published');
    }
    final ref = await _firestore.collection('offers').add(offerData);
    await _writeAudit('offer_created', ref.id, offerData);
  }

  Future<void> updateOffer(String id, Map<String, dynamic> updates) async {
    updates['updatedAt'] = FieldValue.serverTimestamp();
    await _firestore.collection('offers').doc(id).update(updates);
    await _writeAudit('offer_updated', id, updates);
  }

  Future<void> deleteOffer(String id) async {
    await _firestore.collection('offers').doc(id).delete();
    await _writeAudit('offer_deleted', id, {});
  }

  Future<Map<String, dynamic>> fetchAnalyticsData() async {
    final snapshot = await _firestore
        .collection('ride_requests')
        .where('status', isEqualTo: 'completed')
        .get();

    double totalRevenue = 0;
    int totalRides = snapshot.docs.length;
    Map<String, int> locationCounts = {};
    Map<int, double> weeklyRevenue = {for (var i = 0; i < 7; i++) i: 0.0};

    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);

    for (var doc in snapshot.docs) {
      final data = doc.data();
      final fare = (data['fareEstimate'] as num?)?.toDouble() ?? 0.0;
      totalRevenue += fare;

      final pickupAddress = data['pickup']?['address'] as String?;
      if (pickupAddress != null &&
          pickupAddress.isNotEmpty &&
          pickupAddress != 'User pickup location') {
        final parts = pickupAddress.split(',').map((e) => e.trim()).toList();
        String city = parts.first;

        int offset = parts.length - 1;
        if (offset >= 0 && parts[offset].toLowerCase() == 'india') {
          offset--;
        }
        if (offset >= 0 && RegExp(r'^\d+$').hasMatch(parts[offset])) {
          offset--;
        }
        if (offset - 1 >= 0) {
          city = parts[offset - 1].replaceAll(RegExp(r'\d'), '').trim();
        }

        if (city.isNotEmpty) {
          locationCounts[city] = (locationCounts[city] ?? 0) + 1;
        }
      }

      final createdAt = data['createdAt'];
      if (createdAt is Timestamp) {
        final date = createdAt.toDate();
        final diffDays = startOfToday
            .difference(DateTime(date.year, date.month, date.day))
            .inDays;
        if (diffDays >= 0 && diffDays < 7) {
          weeklyRevenue[diffDays] = (weeklyRevenue[diffDays] ?? 0.0) + fare;
        }
      }
    }

    final topLocations = locationCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final activeCaptainsQuery = await _firestore
        .collection('users')
        .where('role', isEqualTo: 'captain')
        .get();

    return {
      'totalRevenue': totalRevenue,
      'totalRides': totalRides,
      'averageFare': totalRides > 0 ? totalRevenue / totalRides : 0.0,
      'weeklyRevenue': weeklyRevenue.values.toList(),
      'topLocations': topLocations
          .take(5)
          .map((e) => {'name': e.key, 'count': e.value})
          .toList(),
      'activeCaptains': activeCaptainsQuery.docs.length,
    };
  }

  Stream<List<Map<String, dynamic>>> streamAnalyticsRides(
    DateTime start,
    DateTime end,
  ) {
    return _firestore
        .collection('ride_requests')
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('createdAt', isLessThan: Timestamp.fromDate(end))
        .snapshots()
        .map((snapshot) {
          return snapshot.docs
              .map((doc) {
                final data = doc.data();
                data['id'] = doc.id;
                return data;
              })
              .where((data) => data['status'] == 'completed')
              .toList();
        });
  }

  Stream<int> streamActiveCaptainsCount() {
    return _firestore
        .collection('users')
        .where('role', isEqualTo: 'captain')
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  Stream<Map<String, dynamic>> streamGlobalSettings() {
    return _firestore
        .collection('config')
        .doc('global_settings')
        .snapshots()
        .map((doc) {
          if (!doc.exists) {
            return {
              'isPlatformActive': true,
              'supportEmail': 'support@sarthi.com',
              'supportPhone': '1800-000-000',
              'activeZones': <String>[],
            };
          }
          return doc.data() as Map<String, dynamic>;
        });
  }

  Future<void> updateGlobalSettings(Map<String, dynamic> updates) async {
    await _firestore
        .collection('config')
        .doc('global_settings')
        .set(updates, SetOptions(merge: true));
    await _writeAudit('settings_updated', 'global_settings', updates);
  }

  Future<void> addActiveZone(String city) async {
    if (city.trim().isEmpty) return;
    await _firestore.collection('config').doc('global_settings').set({
      'activeZones': FieldValue.arrayUnion([city.trim()]),
    }, SetOptions(merge: true));
    await _writeAudit('zone_added', city, {});
  }

  Future<void> removeActiveZone(String city) async {
    await _firestore.collection('config').doc('global_settings').set({
      'activeZones': FieldValue.arrayRemove([city]),
    }, SetOptions(merge: true));
    await _writeAudit('zone_removed', city, {});
  }

  Stream<List<Map<String, dynamic>>> streamSupportTickets() {
    return _firestore
        .collection('support_tickets')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();
        });
  }

  Future<void> resolveTicket(String ticketId, String resolutionMessage) async {
    await _firestore.collection('support_tickets').doc(ticketId).update({
      'status': 'resolved',
      'resolutionMessage': resolutionMessage,
      'resolvedAt': FieldValue.serverTimestamp(),
      'resolvedBy': _auth.currentUser?.uid,
    });
    await _writeAudit('ticket_resolved', ticketId, {
      'resolutionMessage': resolutionMessage,
    });
  }

  Stream<List<Map<String, dynamic>>> streamCampaigns() {
    return _firestore
        .collection('campaigns')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();
        });
  }

  Future<void> createCampaign({
    required String title,
    required String message,
    required String audience,
    required String channel,
    String? subject,
  }) async {
    int recipientCount = 1;
    try {
      Query<Map<String, dynamic>> audQuery;
      if (audience == 'captains' || audience == 'drivers') {
        audQuery = _firestore.collection('users').where('role', isEqualTo: 'captain');
      } else if (audience == 'riders' || audience == 'users' || audience == 'passengers') {
        audQuery = _firestore.collection('users').where('role', isEqualTo: 'user');
      } else {
        audQuery = _firestore.collection('users');
      }
      final countSnap = await audQuery.count().get();
      recipientCount = countSnap.count ?? 1;
    } catch (_) {
      recipientCount = 1;
    }

    final campaignRef = await _firestore.collection('campaigns').add({
      'title': title,
      'name': title,
      'subject': subject ?? title,
      'message': message,
      'body': message,
      'audience': audience,
      'channel': channel,
      'type': channel == 'push' ? 'Push Notification' : (channel == 'sms' ? 'SMS Campaign' : channel),
      'status': 'Active',
      'sent': recipientCount,
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': _auth.currentUser?.email ?? 'Admin',
    });

    if (channel == 'push') {
      try {
        await _firestore.collection('broadcast_notifications').add({
          'title': title,
          'message': message,
          'audience': audience,
          'targetRole': audience == 'captains' ? 'captain' : (audience == 'riders' ? 'user' : 'all'),
          'campaignId': campaignRef.id,
          'createdAt': FieldValue.serverTimestamp(),
          'status': 'active',
        });
      } catch (_) {
        // Fallback gracefully
      }
    }

    await _writeAudit('campaign_created', title, {
      'audience': audience,
      'channel': channel,
      'sent': recipientCount,
    });
  }

  Future<double> fetchTotalRevenue() async {
    try {
      final snap = await _firestore
          .collection('ride_requests')
          .where('status', isEqualTo: 'completed')
          .get();
      double total = 0.0;
      for (final doc in snap.docs) {
        final d = doc.data();
        total += ((d['actualFare'] ?? d['finalFare'] ?? d['fareEstimate']) as num?)?.toDouble() ?? 0.0;
      }
      return total;
    } catch (_) {
      return 0.0;
    }
  }

  Stream<List<Map<String, dynamic>>> streamReviews() {
    return _firestore
        .collection('reviews')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();
        });
  }

  Future<void> updateReviewStatus(String reviewId, String status) async {
    await _firestore.collection('reviews').doc(reviewId).update({
      'status': status,
      'moderatedAt': FieldValue.serverTimestamp(),
      'moderatedBy': _auth.currentUser?.email ?? 'Admin',
    });
    await _writeAudit('review_moderated', reviewId, {'status': status});
  }

  Stream<List<Map<String, dynamic>>> streamActiveEmergencyEvents() {
    return _firestore
        .collection('emergency_events')
        .where('status', isEqualTo: 'active')
        .snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();
        });
  }

  Future<void> resolveEmergencyEvent(
    String eventId,
    String resolutionNotes,
  ) async {
    await _firestore.collection('emergency_events').doc(eventId).update({
      'status': 'resolved',
      'resolutionNotes': resolutionNotes,
      'resolvedAt': FieldValue.serverTimestamp(),
      'resolvedBy': _auth.currentUser?.email ?? _auth.currentUser?.uid,
    });
    await _writeAudit('emergency_resolved', eventId, {'notes': resolutionNotes});
  }

  Map<String, dynamic> _buildAuditPayload(
    String action,
    String targetId,
    Map<String, dynamic> changes,
  ) {
    final actor = _auth.currentUser;
    return {
      'action': action,
      'targetId': targetId,
      'changes': changes,
      'adminUid': actor?.uid,
      'adminEmail': actor?.email,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }

  void _setAuditInTransaction(
    Transaction transaction,
    String action,
    String targetId,
    Map<String, dynamic> changes,
  ) {
    final auditRef = _firestore.collection('admin_audit_logs').doc();
    transaction.set(auditRef, _buildAuditPayload(action, targetId, changes));
  }

  Future<void> _writeAudit(
    String action,
    String targetId,
    Map<String, dynamic> changes,
  ) async {
    await _firestore
        .collection('admin_audit_logs')
        .add(_buildAuditPayload(action, targetId, changes));
  }
}
