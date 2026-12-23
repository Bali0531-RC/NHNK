import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const legacy = MethodChannel('hu.bali0531.nhnk/biometrics');

  var deleteAllFails = false;
  final calls = <String>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(secure, (call) async {
      calls.add(call.method);
      if (call.method == 'deleteAll' && deleteAllFails) {
        throw PlatformException(code: 'broken');
      }
      return null;
    });
    messenger.setMockMethodCallHandler(legacy, (call) async {
      calls.add(call.method);
      return true;
    });
  });

  // Deleting the Keystore keys under the running plugin lost whatever was written
  // next: the saved accounts, or the account just switched to.
  test('a reset empties the secure store and keeps its keys', () async {
    deleteAllFails = false;
    await storage.DataCache.fullCleanReset();
    expect(calls, contains('deleteAll'));
    expect(calls, isNot(contains('hardResetSecureStorage')));
  });

  test('a store that cannot be emptied is hard reset', () async {
    deleteAllFails = true;
    await storage.DataCache.fullCleanReset();
    expect(calls, contains('hardResetSecureStorage'));
  });
}
