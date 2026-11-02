import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/services/app_remote_config.dart';
import 'support/fake_remote_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('empty remote defaults retain built-in provider configuration',
      () async {
    dotenv.testLoad(fileInput: 'FLIXQUEST_API_URL=https://bundled.example');
    SharedPreferences.setMockInitialValues({
      'flixquestAPIURL': 'https://configured.example',
      'flixquestAPIInstances': ['https://configured.example'],
      'tmdb_proxy': 'https://proxy.example',
    });
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final provider = AppDependencyProvider();
    await provider.getFQUrl();
    await provider.getTmdbProxy();
    final config = FakeFirebaseRemoteConfig();
    await AppRemoteConfig.configure(config);
    AppRemoteConfig.apply(config, provider);
    expect(provider.flixquestAPIURL, 'https://configured.example');
    expect(provider.flixquestAPIInstances, ['https://configured.example']);
    expect(provider.tmdbProxy, 'https://proxy.example');
    expect(provider.displayWatchNowButton, true);
    expect(provider.displayDownloadButton, true);
    expect(provider.displayLiveTV, true);
    provider.dispose();
  });
}
