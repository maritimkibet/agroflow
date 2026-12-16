import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Seeds and verifies admin accounts.
///
/// Passwords are never stored or compared in plaintext: documents keep a
/// salted SHA-256 hash under `passwordHash`, and the initial seed password
/// comes from the `ADMIN_INITIAL_PASSWORD` dart-define at build time. If that
/// define is absent, seeding and credential verification fail closed.
class AdminSetupService {
  static final AdminSetupService _instance = AdminSetupService._internal();
  factory AdminSetupService() => _instance;
  AdminSetupService._internal();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static const String _seedPassword =
      String.fromEnvironment('ADMIN_INITIAL_PASSWORD');

  static const List<String> _adminEmails = [
    'devbrian01@gmail.com',
    'brianvocaldo@gmail.com',
  ];

  String _hash(String password) =>
      sha256.convert(utf8.encode('agroflow.admin.v1:$password')).toString();

  /// Ensure admin docs exist (without plaintext passwords) and that any
  /// legacy plaintext `password` field is migrated to `passwordHash`.
  Future<void> initializeDefaultAdmins() async {
    if (_seedPassword.isEmpty) {
      debugPrint(
          'Admin seeding skipped: ADMIN_INITIAL_PASSWORD not provided.');
      return;
    }

    final seedHash = _hash(_seedPassword);

    for (final email in _adminEmails) {
      try {
        final existing = await _firestore
            .collection('admins')
            .where('email', isEqualTo: email)
            .get();

        if (existing.docs.isEmpty) {
          await _firestore.collection('admins').add({
            'email': email,
            'role': 'superAdmin',
            'passwordHash': seedHash,
            'permissions': [
              'user_management',
              'content_moderation',
              'system_admin',
              'analytics_view',
              'support_tickets',
            ],
            'createdAt': DateTime.now().toIso8601String(),
            'lastLogin': null,
            'isActive': true,
            'mustChangePassword': true,
          });
          debugPrint('Created admin: $email');
        } else {
          final doc = existing.docs.first.reference;
          final data = existing.docs.first.data();
          final updates = <String, dynamic>{
            'mustChangePassword': true,
          };
          if (data['passwordHash'] == null) {
            updates['passwordHash'] = seedHash;
          }
          if (data['password'] != null) {
            // Legacy plaintext field from earlier versions: remove it.
            updates['password'] = FieldValue.delete();
          }
          await doc.update(updates);
          debugPrint('Reconciled admin: $email');
        }
      } catch (e) {
        debugPrint('Error setting up admin $email: $e');
      }
    }
  }

  /// Verify admin credentials against the stored `passwordHash`.
  /// Returns the admin document data on success, otherwise null.
  Future<Map<String, dynamic>?> verifyAdminCredentials(
      String email, String password) async {
    try {
      final adminQuery = await _firestore
          .collection('admins')
          .where('email', isEqualTo: email)
          .where('isActive', isEqualTo: true)
          .get();

      if (adminQuery.docs.isEmpty) {
        return null;
      }

      final adminDoc = adminQuery.docs.first;
      final adminData = adminDoc.data();
      final storedHash = adminData['passwordHash'] as String?;

      if (storedHash != null && storedHash == _hash(password)) {
        await adminDoc.reference.update({
          'lastLogin': DateTime.now().toIso8601String(),
        });
        return adminData;
      }

      // Fail closed: no plaintext fallback.
      return null;
    } catch (e) {
      debugPrint('Error verifying admin credentials: $e');
      return null;
    }
  }

  /// Update an admin password, storing only the hash.
  Future<bool> updateAdminPassword(
      String adminId, String newPassword) async {
    try {
      await _firestore.collection('admins').doc(adminId).update({
        'passwordHash': _hash(newPassword),
        'mustChangePassword': false,
        'lastPasswordChange': DateTime.now().toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('Error updating admin password: $e');
      return false;
    }
  }
}
