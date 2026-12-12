import 'package:eyzflow_push/eyzflow_push.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uses the eyzflow.deviceId key', () {
    expect(SharedPreferencesDeviceIdStore.defaultKey, 'eyzflow.deviceId');
  });

  test('reads an id that is already stored (the player made it)', () async {
    SharedPreferences.setMockInitialValues({'eyzflow.deviceId': 'player-id'});
    expect(await SharedPreferencesDeviceIdStore().read(), 'player-id');
  });

  test('creates a UUID v4 once and keeps it', () async {
    SharedPreferences.setMockInitialValues({});
    final first = await SharedPreferencesDeviceIdStore().read();
    final second = await SharedPreferencesDeviceIdStore().read();

    expect(first, matches(_uuidV4));
    expect(second, first);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('eyzflow.deviceId'), first);
  });

  test('an empty stored value is replaced', () async {
    SharedPreferences.setMockInitialValues({'eyzflow.deviceId': ''});
    expect(await SharedPreferencesDeviceIdStore().read(), matches(_uuidV4));
  });

  test('the app can pass its own id', () async {
    expect(await MemoryDeviceIdStore('app-id').read(), 'app-id');
  });

  test('newUuidV4 makes distinct v4 ids', () {
    final ids = {for (var i = 0; i < 200; i++) newUuidV4()};
    expect(ids, hasLength(200));
    expect(ids.every(_uuidV4.hasMatch), isTrue);
  });
}
