import 'dart:convert';

import 'package:deeplink/data/app_services.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/models/model_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'online provider records drive the directory and fetch every page',
    () async {
      final pages = <int>[];
      final client = MockClient((request) async {
        if (request.url.host == 'models.dev') {
          return http.Response(
            jsonEncode({
              'metadata-only': {
                'name': 'Metadata provider',
                'api': 'https://metadata.example.test/v1',
                'npm': '@ai-sdk/openai-compatible',
                'models': {
                  'm1': {
                    'id': 'm1',
                    'name': 'Online model',
                    'limit': {'context': 4200},
                  },
                },
              },
            }),
            200,
          );
        }
        expect(request.url.host, 'api.openmodels.run');
        expect(request.url.path, '/api/providers');
        final page = int.parse(request.url.queryParameters['page']!);
        pages.add(page);
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'remote-$page',
                'name': 'Provider $page',
                'api_base_url': 'https://provider$page.example.test/v1',
                'compatibility': page == 1 ? 'openai' : 'anthropic',
              },
            ],
            'pagination': {'page': page, 'total_pages': 2},
          }),
          200,
        );
      });
      final container = ProviderContainer(
        overrides: [httpClientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      final initial = await container.read(modelCatalogProvider.future);
      expect(initial.isOnline, isFalse);
      final controller = container.read(modelCatalogProvider.notifier);
      await controller.refreshDirectory();
      await controller.refreshDirectory();
      final catalog = container.read(modelCatalogProvider).requireValue;
      expect(catalog.isOnline, isTrue);
      expect(
        catalog.endpoints.keys,
        unorderedEquals(['remote-1', 'remote-2', 'metadata-only']),
      );
      expect(catalog.endpoints['remote-2']!.protocol, ModelProtocol.anthropic);
      expect(catalog.models['metadata-only']!.single.contextSize, 4200);
      expect(pages, [1, 2]);
    },
  );
}
