import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';
import '../models/crop_task.dart';
import '../models/user.dart';
import '../models/product.dart';
import '../models/crop_data.dart';

class HiveService {
  // Box names
  static const String taskBoxName = 'crop_tasks';
  static const String userBoxName = 'users';
  static const String productBoxName = 'products';
  static const String cropDataBoxName = 'crop_data';
  static const String settingsBoxName = 'settings';

  // Initialize Hive and register adapters
  Future<void> initializeHive() async {
    try {
      // Register type adapters if not already registered
      if (!Hive.isAdapterRegistered(0)) {
        Hive.registerAdapter(CropTaskAdapter());
      }
      if (!Hive.isAdapterRegistered(1)) {
        Hive.registerAdapter(UserAdapter());
      }
      if (!Hive.isAdapterRegistered(2)) {
        Hive.registerAdapter(UserRoleAdapter());
      }
      if (!Hive.isAdapterRegistered(3)) {
        Hive.registerAdapter(ProductAdapter());
      }
      if (!Hive.isAdapterRegistered(4)) {
        Hive.registerAdapter(ProductTypeAdapter());
      }
      if (!Hive.isAdapterRegistered(5)) {
        Hive.registerAdapter(ListingTypeAdapter());
      }
      if (!Hive.isAdapterRegistered(6)) {
        Hive.registerAdapter(CropDataAdapter());
      }
      if (!Hive.isAdapterRegistered(7)) {
        Hive.registerAdapter(WateringScheduleAdapter());
      }

      // Open boxes
      await Hive.openBox<CropTask>(taskBoxName);
      await Hive.openBox<User>(userBoxName);
      await Hive.openBox<Product>(productBoxName);
      await Hive.openBox<CropData>(cropDataBoxName);
      await Hive.openBox(settingsBoxName);
    } catch (e) {
      // If boxes are already open, continue
      debugPrint('Hive initialization warning: $e');
    }
  }

  // Hive boxes
  Box<CropTask> get taskBox => Hive.box<CropTask>(taskBoxName);
  Box<User> get userBox => Hive.box<User>(userBoxName);
  Box<Product> get productBox => Hive.box<Product>(productBoxName);
  Box<CropData> get cropDataBox => Hive.box<CropData>(cropDataBoxName);
  Box get settingsBox => Hive.box(settingsBoxName);

  // ========== Crop Task Methods ==========
  Future<void> addOrUpdateTask(CropTask task) async {
    await taskBox.put(task.id, task);
  }

  Future<void> deleteTask(String id) async {
    await taskBox.delete(id);
  }

  List<CropTask> getAllTasks() {
    return taskBox.values.toList();
  }

  List<CropTask> getTasksSortedByDate() {
    final tasks = getAllTasks();
    tasks.sort((a, b) => a.date.compareTo(b.date));
    return tasks;
  }

  List<CropTask> getTasksForDate(DateTime date) {
    return taskBox.values.where((task) =>
      task.date.year == date.year &&
      task.date.month == date.month &&
      task.date.day == date.day
    ).toList();
  }

  // ========== User Methods ==========
  Future<void> saveUser(User user) async {
    await userBox.put(user.id, user);
  }

  User? getCurrentUser() {
    final currentUserId = settingsBox.get('current_user_id');
    if (currentUserId != null) {
      return userBox.get(currentUserId);
    }
    return null;
  }

  Future<void> setCurrentUser(User user) async {
    await settingsBox.put('current_user_id', user.id);
  }

  Future<User?> getUserByEmail(String email) async {
    final users = userBox.values.toList();
    try {
      return users.firstWhere(
        (user) => user.email?.toLowerCase() == email.toLowerCase(),
      );
    } catch (e) {
      return null;
    }
  }

  Future<void> logout() async {
    await settingsBox.delete('current_user_id');
  }

  // ========== Local Credential Methods ==========
  // Per-user random salt + SHA-256. Salt is stored alongside the hash so
  // verification doesn't require a fixed app-wide constant.
  // Storage keys:
  //   pwd_hash_<email>  → "<hex-salt>:<hex-hash>"
  // Legacy accounts (no entry) are detected by hasCredential() returning false.

  static final Random _rng = Random.secure();

  String _saltKey(String email) =>
      'pwd_hash_${email.trim().toLowerCase()}';

  String _generateSalt() =>
      List.generate(16, (_) => _rng.nextInt(256))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

  String _hashWithSalt(String password, String salt) =>
      sha256.convert(utf8.encode('$salt:$password')).toString();

  Future<void> saveCredential(String email, String password) async {
    final salt = _generateSalt();
    final hash = _hashWithSalt(password, salt);
    await settingsBox.put(_saltKey(email), '$salt:$hash');
  }

  bool hasCredential(String email) =>
      settingsBox.containsKey(_saltKey(email));

  bool verifyCredential(String email, String password) {
    final stored = settingsBox.get(_saltKey(email)) as String?;
    if (stored == null) return false;
    final sep = stored.indexOf(':');
    if (sep < 0) return false;
    final salt = stored.substring(0, sep);
    final expectedHash = stored.substring(sep + 1);
    return _hashWithSalt(password, salt) == expectedHash;
  }

  List<String> getAllCrops() {
    final user = getCurrentUser();
    return user?.crops ?? [];
  }

  // ========== Product Methods ==========
  Future<void> addProduct(Product product) async {
    await productBox.put(product.id, product);
  }

  Future<void> deleteProduct(String id) async {
    await productBox.delete(id);
  }

  List<Product> getAllProducts() {
    return productBox.values.toList();
  }

  Product? getProductById(String productId) {
    return productBox.values.firstWhere(
      (product) => product.id == productId,
      orElse: () => Product.empty(),
    );
  }

  List<Product> getProductsByType(ProductType type) {
    return productBox.values
        .where((product) => product.type == type)
        .toList();
  }

  List<Product> getProductsByListingType(ListingType listingType) {
    return productBox.values
        .where((product) => product.listingType == listingType)
        .toList();
  }

  List<Product> getProductsByLocation(String location) {
    return productBox.values.where((product) =>
      product.location != null &&
      product.location!.toLowerCase().contains(location.toLowerCase())
    ).toList();
  }

  // ========== Crop Data Methods ==========
  Future<void> saveCropData(CropData cropData) async {
    await cropDataBox.put(cropData.id, cropData);
  }

  CropData? getCropDataById(String id) {
    return cropDataBox.get(id);
  }

  List<CropData> getAllCropData() {
    return cropDataBox.values.toList();
  }

  Future<void> initializeCropData() async {
    if (cropDataBox.isEmpty) {
      final predefinedCrops = CropDataRepository.getCropData();
      for (var cropData in predefinedCrops.values) {
        await saveCropData(cropData);
      }
    }
  }

  // ========== Settings Methods ==========
  Future<void> setFirstLaunch(bool value) async {
    await settingsBox.put('first_launch', value);
  }

  bool isFirstLaunch() {
    return settingsBox.get('first_launch', defaultValue: true);
  }

  Future<void> saveTask(CropTask newTask) async {}

  void init() {}

  // ========== Generic Data Methods ==========
  Future<void> saveData(String key, dynamic value) async {
    await settingsBox.put(key, value);
  }

  Future<dynamic> getData(String key) async {
    return settingsBox.get(key);
  }

  Future<void> removeData(String key) async {
    await settingsBox.delete(key);
  }

  // ========== Data Management Methods ==========
  
  /// Clear all user data (for logout or role reset)
  Future<void> clearAllData() async {
    await taskBox.clear();
    await userBox.clear();
    await productBox.clear();
    await settingsBox.clear();
  }

  /// Clear only user-specific data (keep products for marketplace)
  Future<void> clearUserData() async {
    await taskBox.clear();
    await userBox.clear();
    await settingsBox.delete('current_user_id');
  }

  /// Get storage statistics
  Map<String, int> getStorageStats() {
    return {
      'tasks': taskBox.length,
      'users': userBox.length,
      'products': productBox.length,
      'cropData': cropDataBox.length,
      'settings': settingsBox.length,
    };
  }
}
