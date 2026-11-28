import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../../../../core/analytics/analytics_logger.dart';

class AuthRepository {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  Future<void>? _googleInitFuture;

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  User? get currentUser => _auth.currentUser;

  /// True when the signed-in account has an email/password credential linked.
  bool get hasPasswordProvider =>
      _auth.currentUser?.providerData.any(
        (info) => info.providerId == EmailAuthProvider.PROVIDER_ID,
      ) ??
      false;

  Future<void> _ensureGoogleSignInInitialized() async {
    final pending = _googleInitFuture ??= _googleSignIn.initialize();
    try {
      await pending;
    } catch (_) {
      _googleInitFuture = null;
      rethrow;
    }
  }

  Future<UserCredential> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final cred = await _auth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
    if (cred.user != null) {
      AnalyticsLogger.logAuthSuccess(cred.user!.uid, 'email');
    }
    return cred;
  }

  /// Signs in with Google via Credential Manager / Google Sign-In SDK.
  /// Returns `null` if the user dismisses the account picker.
  Future<UserCredential?> signInWithGoogle() async {
    await _ensureGoogleSignInInitialized();
    if (!_googleSignIn.supportsAuthenticate()) {
      throw UnsupportedError(
        'Google Sign-In is not supported on this platform.',
      );
    }

    final GoogleSignInAccount account;
    try {
      account = await _googleSignIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return null;
      }
      rethrow;
    }

    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw Exception('Google Sign-In did not return an ID token.');
    }

    final credential = GoogleAuthProvider.credential(idToken: idToken);
    final cred = await _auth.signInWithCredential(credential);
    if (cred.user != null) {
      AnalyticsLogger.logAuthSuccess(cred.user!.uid, 'google');
    }
    return cred;
  }

  Future<UserCredential> _createUserWithEmailAndPassword(
    String email,
    String password,
  ) async {
    return await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  Future<UserCredential> signUpWithEmail({
    required String email,
    required String password,
    required String name,
    String? phone,
  }) async {
    final cred = await _createUserWithEmailAndPassword(email, password);
    if (cred.user != null) {
      await cred.user!.updateDisplayName(name);
      AnalyticsLogger.logAuthSuccess(cred.user!.uid, 'email_signup');
    }
    return cred;
  }

  Future<void> signOut() async {
    await _auth.signOut();
    try {
      await _ensureGoogleSignInInitialized();
      await _googleSignIn.signOut();
    } catch (_) {
      // Ignore Google sign-out errors if plugin state isn't active.
    }
  }

  Future<void> sendPasswordResetEmail(String email) async {
    await _auth.sendPasswordResetEmail(email: email);
  }

  Future<void> reauthenticate(String password) async {
    final user = _auth.currentUser;
    if (user != null && user.email != null) {
      final credential = EmailAuthProvider.credential(
        email: user.email!,
        password: password,
      );
      await user.reauthenticateWithCredential(credential);
    } else {
      throw Exception('User is not logged in or email is null');
    }
  }

  Future<void> updateEmail(String newEmail) async {
    final user = _auth.currentUser;
    if (user != null) {
      await user.verifyBeforeUpdateEmail(newEmail);
    }
  }

  Future<void> updatePassword(String newPassword) async {
    final user = _auth.currentUser;
    if (user != null) {
      await user.updatePassword(newPassword);
    }
  }
}
