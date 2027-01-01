import 'dart:async';
import 'auth_user.dart';

abstract class AuthRepository {
  Stream<AuthUser?> get authStateChanges;
  AuthUser? get currentUser;
  Future<AuthUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  });
  Future<AuthUser> signUpWithEmailAndPassword({
    required String email,
    required String password,
    required String displayName,
    String? emailRedirectTo,
  });
  Future<void> resendVerificationEmail(
    String email, {
    String? redirectTo,
  });
  Future<AuthUser?> refreshCurrentUser();
  Future<void> sendPasswordResetEmail(String email, {String? redirectTo});
  Future<void> updatePassword(String newPassword);
  Future<void> reauthenticateWithPassword({
    required String email,
    required String password,
  });
  Future<void> deleteAccount();
  Future<void> signOut();
}
