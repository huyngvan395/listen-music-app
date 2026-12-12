import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/router/app_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'matches the four branches and the player, lyrics and playlist URLs',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      const paths = {
        '/': '/',
        '/search': '/search',
        '/lofi': '/lofi',
        '/library': '/library',
        '/playlist/123': '/playlist/:id',
        '/player': '/player',
        '/lyrics?tab=tracklist': '/lyrics',
      };

      for (final entry in paths.entries) {
        final match = router.configuration.findMatch(Uri.parse(entry.key));
        expect(match.isError, isFalse, reason: entry.key);
        expect(match.fullPath, entry.value);
      }
    },
  );

  test(
    'preserves decoded search and playlist parameters and rejects unknown URLs',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      final search = router.configuration.findMatch(
        Uri(path: '/search', queryParameters: {'q': 'Sơn Tùng M-TP'}),
      );
      final playlist = router.configuration.findMatch(
        Uri(pathSegments: ['', 'playlist', 'danh sách/1']),
      );

      expect(search.uri.queryParameters['q'], 'Sơn Tùng M-TP');
      expect(playlist.pathParameters['id'], 'danh sách/1');
      expect(
        router.configuration.findMatch(Uri.parse('/not-a-page')).isError,
        isTrue,
      );
      expect(
        router.configuration.findMatch(Uri.parse('/playlist')).isError,
        isTrue,
      );
    },
  );
}
