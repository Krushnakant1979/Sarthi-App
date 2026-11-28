import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/auth_repository.dart';
import '../data/user_repository.dart';
import '../domain/app_user.dart';
import '../../../../app/app_config.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository();
});

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return UserRepository();
});

final authStateProvider = StreamProvider<User?>((ref) {
  return ref.watch(authRepositoryProvider).authStateChanges;
});

final currentUserProvider = FutureProvider<AppUser?>((ref) async {
  final user = ref.watch(authStateProvider).value;
  if (user != null) {
    // Use ref.read inside async body — ref.watch would create unintended subscriptions
    final userRepo = ref.read(userRepositoryProvider);
    var appUser = await userRepo.getUser(user.uid);

    // Auto-repair missing Firestore document if Auth exists (never auto-create Admin)
    if (appUser == null) {
      final appType = ref.read(appConfigProvider).appType;
      if (appType == AppType.admin) {
        return null;
      }
      final role = appType == AppType.captain ? 'captain' : 'user';
      final displayName = user.displayName?.trim();
      final fallbackName = role == 'captain' ? 'New Captain' : 'New User';

      appUser = await userRepo.createUserIfAbsent(
        AppUser(
          uid: user.uid,
          email: user.email ?? 'No Email',
          name: (displayName != null && displayName.isNotEmpty)
              ? displayName
              : fallbackName,
          phone: user.phoneNumber,
          role: role,
          profilePictureUrl: user.photoURL,
          createdAt: DateTime.now(),
        ),
      );
    }

    return appUser;
  }
  return null;
});

final mySupportTicketsProvider = StreamProvider<List<Map<String, dynamic>>>((
  ref,
) {
  final user = ref.watch(authStateProvider).value;
  if (user == null) return const Stream.empty();
  return ref.watch(userRepositoryProvider).streamMyTickets(user.uid);
});
