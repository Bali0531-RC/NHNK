// Typed SharedPreferences entries. Each one knows its key, its default, its
// current value and whether it outlives a logout, so loading, saving and
// wiping are a loop over a list instead of five hand-written places per value.
import 'package:shared_preferences/shared_preferences.dart';

abstract class Pref<T> {
  Pref(this.key, this.fallback, {this.keepOnLogout = false}) : _value = fallback;

  final String key;
  final T fallback;

  /// A device preference (theme, notifications, language) rather than data of
  /// the signed-in account: it is written back after logout clears the store.
  final bool keepOnLogout;

  T _value;
  T get value => _value;

  /// The stored value, or [fallback] when it is missing or of another type.
  T read(SharedPreferences prefs);
  Future<void> write(SharedPreferences prefs, T value);

  void load(SharedPreferences prefs) => _value = read(prefs);

  Future<void> set(T value) async {
    _value = value;
    await write(await SharedPreferences.getInstance(), value);
  }

  /// Called after the store has been cleared.
  Future<void> afterClear() async {
    if (keepOnLogout) {
      await set(_value);
    } else {
      _value = fallback;
    }
  }
}

/// A yes/no value stored as 0 or 1, the format the app has always used.
class FlagPref extends Pref<bool> {
  FlagPref(super.key, super.fallback, {super.keepOnLogout});

  @override
  bool read(SharedPreferences prefs) {
    final v = prefs.get(key);
    return v is int ? v != 0 : fallback;
  }

  @override
  Future<void> write(SharedPreferences prefs, bool value) => prefs.setInt(key, value ? 1 : 0);

  /// The older setters take an int; null means the default.
  Future<void> setInt(int? value) => set(value == null ? fallback : value != 0);
}

/// A yes/no value stored as a real bool (the newer keys).
class BoolPref extends Pref<bool> {
  BoolPref(super.key, super.fallback, {super.keepOnLogout});

  @override
  bool read(SharedPreferences prefs) {
    final v = prefs.get(key);
    return v is bool ? v : fallback;
  }

  @override
  Future<void> write(SharedPreferences prefs, bool value) => prefs.setBool(key, value);
}

class IntPref extends Pref<int> {
  IntPref(super.key, super.fallback, {super.keepOnLogout});

  @override
  int read(SharedPreferences prefs) {
    final v = prefs.get(key);
    return v is int ? v : fallback;
  }

  @override
  Future<void> write(SharedPreferences prefs, int value) => prefs.setInt(key, value);
}

class DoublePref extends Pref<double> {
  DoublePref(super.key, super.fallback, {super.keepOnLogout});

  @override
  double read(SharedPreferences prefs) {
    final v = prefs.get(key);
    return v is double ? v : (v is int ? v.toDouble() : fallback);
  }

  @override
  Future<void> write(SharedPreferences prefs, double value) => prefs.setDouble(key, value);
}

class StringPref extends Pref<String> {
  StringPref(super.key, super.fallback, {super.keepOnLogout});

  @override
  String read(SharedPreferences prefs) {
    final v = prefs.get(key);
    return v is String ? v : fallback;
  }

  @override
  Future<void> write(SharedPreferences prefs, String value) => prefs.setString(key, value);
}

class StringListPref extends Pref<List<String>> {
  // Growable, like the lists this replaced: callers may add to what they get.
  StringListPref(String key, {bool keepOnLogout = false}) : super(key, <String>[], keepOnLogout: keepOnLogout);

  @override
  List<String> read(SharedPreferences prefs) {
    try {
      return List.of(prefs.getStringList(key) ?? const <String>[]);
    } catch (_) {
      return <String>[];
    }
  }

  @override
  Future<void> write(SharedPreferences prefs, List<String> value) => prefs.setStringList(key, value);
}
