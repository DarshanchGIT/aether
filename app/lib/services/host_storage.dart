import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/models.dart';

/// Persistence contract for paired laptops, pinned projects, and theme preferences.
abstract class HostStorage {
  Future<List<PairedHost>> loadHosts();
  Future<void> saveHosts(List<PairedHost> hosts);
  Future<ThemeMode> loadThemeMode();
  Future<void> saveThemeMode(ThemeMode mode);
  Future<List<PinnedProject>> loadPinnedProjects();
  Future<void> savePinnedProjects(List<PinnedProject> projects);
  Future<AccessMode> loadDefaultAccessMode();
  Future<void> saveDefaultAccessMode(AccessMode mode);
}

/// Keystore-backed storage using [FlutterSecureStorage] with graceful
/// in-memory fallback when running in widget/unit test environments.
class SecureHostStorage implements HostStorage {
  SecureHostStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _hostsKey = 'aether.paired_hosts.v1';
  static const _themeKey = 'aether.theme_mode.v1';
  static const _pinnedProjectsKey = 'aether.pinned_projects.v1';
  static const _defaultAccessModeKey = 'aether.default_access_mode.v1';

  final FlutterSecureStorage _storage;
  final Map<String, String> _fallbackMemory = {};

  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } on MissingPluginException {
      return _fallbackMemory[key];
    } on PlatformException {
      return _fallbackMemory[key];
    }
  }

  Future<void> _write(String key, String value) async {
    _fallbackMemory[key] = value;
    try {
      await _storage.write(key: key, value: value);
    } on MissingPluginException {
      // Fallback already populated in memory for tests/headless runs.
    } on PlatformException {
      // Ignore platform keystore unavailability during headless tests.
    }
  }

  @override
  Future<List<PairedHost>> loadHosts() async {
    final raw = await _read(_hostsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => PairedHost.fromJson(Map<String, dynamic>.from(e)))
          .where((h) => h.machineId.isNotEmpty && h.token.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> saveHosts(List<PairedHost> hosts) async {
    final encoded = jsonEncode(
      hosts.map((h) => h.toJson()).toList(growable: false),
    );
    await _write(_hostsKey, encoded);
  }

  @override
  Future<ThemeMode> loadThemeMode() async {
    final raw = await _read(_themeKey);
    return raw == 'light' ? ThemeMode.light : ThemeMode.dark;
  }

  @override
  Future<void> saveThemeMode(ThemeMode mode) async {
    await _write(_themeKey, mode == ThemeMode.light ? 'light' : 'dark');
  }

  @override
  Future<List<PinnedProject>> loadPinnedProjects() async {
    final raw = await _read(_pinnedProjectsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => PinnedProject.fromJson(Map<String, dynamic>.from(e)))
          .where((p) => p.machineId.isNotEmpty && p.cwd.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> savePinnedProjects(List<PinnedProject> projects) async {
    final encoded = jsonEncode(
      projects.map((p) => p.toJson()).toList(growable: false),
    );
    await _write(_pinnedProjectsKey, encoded);
  }

  @override
  Future<AccessMode> loadDefaultAccessMode() async {
    final raw = await _read(_defaultAccessModeKey);
    return AccessMode.fromWire(raw, fallback: AccessMode.autoEdit);
  }

  @override
  Future<void> saveDefaultAccessMode(AccessMode mode) async {
    await _write(_defaultAccessModeKey, mode.wireName);
  }
}

/// Pure in-memory [HostStorage] implementation for unit and widget tests.
class InMemoryHostStorage implements HostStorage {
  InMemoryHostStorage({
    List<PairedHost> initialHosts = const [],
    ThemeMode initialThemeMode = ThemeMode.dark,
    List<PinnedProject> initialPinnedProjects = const [],
    AccessMode initialDefaultAccessMode = AccessMode.autoEdit,
  }) : _hosts = List.of(initialHosts),
       _themeMode = initialThemeMode,
       _pinnedProjects = List.of(initialPinnedProjects),
       _defaultAccessMode = initialDefaultAccessMode;

  List<PairedHost> _hosts;
  ThemeMode _themeMode;
  List<PinnedProject> _pinnedProjects;
  AccessMode _defaultAccessMode;

  @override
  Future<List<PairedHost>> loadHosts() async => List.unmodifiable(_hosts);

  @override
  Future<void> saveHosts(List<PairedHost> hosts) async {
    _hosts = List.of(hosts);
  }

  @override
  Future<ThemeMode> loadThemeMode() async => _themeMode;

  @override
  Future<void> saveThemeMode(ThemeMode mode) async {
    _themeMode = mode;
  }

  @override
  Future<List<PinnedProject>> loadPinnedProjects() async =>
      List.unmodifiable(_pinnedProjects);

  @override
  Future<void> savePinnedProjects(List<PinnedProject> projects) async {
    _pinnedProjects = List.of(projects);
  }

  @override
  Future<AccessMode> loadDefaultAccessMode() async => _defaultAccessMode;

  @override
  Future<void> saveDefaultAccessMode(AccessMode mode) async {
    _defaultAccessMode = mode;
  }
}
