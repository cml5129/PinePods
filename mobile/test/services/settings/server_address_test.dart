// People sign in with a slash after the address, which must not end up in the middle of a path.

import 'package:flutter_test/flutter_test.dart';
import 'package:pinepods_mobile/bloc/settings/settings_bloc.dart';
import 'package:pinepods_mobile/services/settings/mobile_settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a saved address loses its slash, and so does a new one', () async {
    SharedPreferences.setMockInitialValues({'pinepods_server': 'https://pods.test/'});
    final settings = (await MobileSettingsService.instance())!;
    expect(settings.pinepodsServer, 'https://pods.test');

    final bloc = SettingsBloc(settings);
    expect(bloc.currentSettings.pinepodsServer, 'https://pods.test');
    bloc.setPinepodsServer('https://other.test/pods//');
    await pumpEventQueue();
    expect(bloc.currentSettings.pinepodsServer, 'https://other.test/pods');
    expect(settings.pinepodsServer, 'https://other.test/pods');
  });
}
