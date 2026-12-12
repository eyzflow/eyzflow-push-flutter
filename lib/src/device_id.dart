import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps a stable id for this device, sent as `x-device-id` so a device
/// counts once across the EYZFlow players and push.
// A named extension point the host implements (keychain, its own storage).
// ignore: one_member_abstracts
abstract interface class EYZFlowDeviceIdStore {
  /// The stored id, created and stored on first use.
  Future<String> read();
}

/// The device id in shared preferences under `eyzflow.deviceId`, the key the
/// EYZFlow Flutter player uses. Falls back to an id for the process when the
/// plugin is missing.
final class SharedPreferencesDeviceIdStore implements EYZFlowDeviceIdStore {
  SharedPreferencesDeviceIdStore({this.key = defaultKey});

  static const defaultKey = 'eyzflow.deviceId';

  final String key;
  static String? _memory;

  @override
  Future<String> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(key);
      if (stored != null && stored.isNotEmpty) return stored;
      final id = newUuidV4();
      await prefs.setString(key, id);
      return id;
    } on MissingPluginException catch (error) {
      debugPrint('[eyzflow-push] device id not stored: $error');
      return _memory ??= newUuidV4();
    }
  }
}

/// A fixed id the app passes, or an id for the life of the process.
final class MemoryDeviceIdStore implements EYZFlowDeviceIdStore {
  MemoryDeviceIdStore([String? id]) : _id = id;

  String? _id;

  @override
  Future<String> read() async => _id ??= newUuidV4();
}

/// A random (version 4) UUID.
String newUuidV4([Random? random]) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
