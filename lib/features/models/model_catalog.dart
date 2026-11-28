import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../data/app_services.dart';
import '../chat/chat_models.dart';

const commonProviders = [
  'deepseek',
  'openai',
  'anthropic',
  'openrouter',
  'siliconflow',
  'moonshotai-cn',
  'alibaba-cn',
  'zhipuai',
  'minimax-cn',
  'opencode-go',
];

class ModelCatalog {
  const ModelCatalog(this.endpoints, this.models);

  final Map<String, ModelEndpoint> endpoints;
  final Map<String, List<ModelOption>> models;

  List<ModelOption> forEndpoint(ModelEndpoint endpoint) {
    final listed =
        models[endpoint.catalogId] ??
        (endpoint.id == 'deepseek'
            ? ModelOption.defaults
            : const <ModelOption>[]);
    final manual = endpoint.manualModel;
    return [
      if (manual.isNotEmpty && !listed.any((model) => model.id == manual))
        ModelOption(manual, manual, const [ThinkingEffort.none]),
      ...listed,
    ];
  }
}

final modelCatalogProvider =
    AsyncNotifierProvider<ModelCatalogController, ModelCatalog>(
      ModelCatalogController.new,
    );

class ModelCatalogController extends AsyncNotifier<ModelCatalog> {
  @override
  Future<ModelCatalog> build() async {
    final data = await Future.wait([
      rootBundle.loadString('assets/catalog/providers.json'),
      rootBundle.loadString('assets/catalog/catalog.json'),
    ]);
    final directory = (jsonDecode(data[0]) as Map)['providers'] as List;
    final core = (jsonDecode(data[1]) as Map)['core'] as List;
    final endpoints = <String, ModelEndpoint>{};
    for (final item in [...directory, ...core]) {
      if (item case {
        'id': final String id,
        'name': final String name,
        'api': final String api,
        'compat': final String compat,
      }) {
        if (api.startsWith('https://')) {
          endpoints[id] = ModelEndpoint(
            id,
            name,
            api,
            ModelProtocol.values.byName(compat),
            catalogId: id,
          );
        }
      }
    }
    endpoints['deepseek'] = ModelEndpoint.deepSeek;
    return ModelCatalog(endpoints, {
      for (final item in core.cast<Map>())
        item['id'] as String: _parseModels(item['models'] as List? ?? const []),
    });
  }

  Future<void> refreshDirectory() async {
    final current = await future;
    final client = ref.read(httpClientProvider);
    final results = await Future.wait([
      _download(client, Uri.https('models.dev', '/api.json')),
      _download(
        client,
        Uri.https('api.openmodels.run', '/api/providers', {
          'page': '1',
          'limit': '100',
        }),
      ),
    ]);
    final updated = await Isolate.run(
      () => _mergeCatalog(current, results[0], results[1]),
    );
    if (ref.mounted) state = AsyncData(updated);
  }
}

Future<String?> _download(http.Client client, Uri uri) async {
  try {
    final response = await client.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode == 200) return utf8.decode(response.bodyBytes);
  } catch (_) {
    // The offline catalog remains usable if one catalog service is unavailable.
  }
  return null;
}

ModelCatalog _mergeCatalog(
  ModelCatalog current,
  String? modelsJson,
  String? providersJson,
) {
  final endpoints = {...current.endpoints};
  final models = {...current.models};
  final providerBody = _decodeDirectory(providersJson);
  final modelsBody = _decodeDirectory(modelsJson);
  if (providerBody == null && modelsBody == null) {
    throw const FormatException('目录暂时不可用，仍可使用内置供应商。');
  }
  if (providerBody case {'items': final List items}) {
    for (final item in items) {
      if (item case {
        'id': final String id,
        'name': final String name,
        'api_base_url': final String api,
        'compatibility': final String compat,
      }) {
        if (!endpoints.containsKey(id) &&
            _isProviderBase(api) &&
            ['openai', 'anthropic'].contains(compat)) {
          endpoints[id] = ModelEndpoint(
            id,
            name,
            api,
            ModelProtocol.values.byName(compat),
            catalogId: id,
          );
        }
      }
    }
  }
  if (modelsBody != null) {
    for (final value in modelsBody.entries) {
      if (value.key is! String || value.value is! Map) continue;
      final id = value.key as String;
      final item = value.value as Map;
      final package = item['npm'];
      final api = item['api'];
      final name = item['name'];
      if (!endpoints.containsKey(id) &&
          api is String &&
          _isProviderBase(api) &&
          name is String) {
        final protocol = switch (package) {
          '@ai-sdk/anthropic' => ModelProtocol.anthropic,
          '@ai-sdk/openai' ||
          '@ai-sdk/openai-compatible' => ModelProtocol.openai,
          _ => null,
        };
        if (protocol != null) {
          endpoints[id] = ModelEndpoint(id, name, api, protocol, catalogId: id);
        }
      }
      final raw = item['models'];
      if (endpoints.containsKey(id) && raw is Map) {
        models[id] = _parseModels(raw.values);
      }
    }
  }
  endpoints['deepseek'] = ModelEndpoint.deepSeek;
  return ModelCatalog(endpoints, models);
}

Map? _decodeDirectory(String? json) {
  if (json == null) return null;
  try {
    final data = jsonDecode(json);
    return data is Map && data.isNotEmpty ? data : null;
  } on FormatException {
    return null;
  }
}

bool _isProviderBase(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;
}

List<ModelOption> _parseModels(Iterable<dynamic> values) {
  final result = <ModelOption>[];
  for (final value in values) {
    if (value is! Map ||
        value['id'] is! String ||
        value['status'] == 'deprecated') {
      continue;
    }
    final modalities = value['modalities'];
    final input =
        value['in'] ?? (modalities is Map ? modalities['input'] : null);
    if (input is List && !input.contains('text')) continue;
    final explicitEfforts = value['effort'];
    final allowed = explicitEfforts is List
        ? explicitEfforts.whereType<String>().toSet()
        : <String>{};
    if (value['reasoning_options'] case final List options) {
      for (final option in options) {
        if (option case {'type': 'effort', 'values': final List items}) {
          allowed.addAll(items.whereType<String>());
        }
      }
    }
    final limit = value['limit'];
    final context = value['ctx'] ?? (limit is Map ? limit['context'] : null);
    final id = value['id'] as String;
    final name = value['name'];
    result.add(
      ModelOption(id, name is String ? name : id, [
        ThinkingEffort.none,
        for (final effort in ThinkingEffort.values.skip(1))
          if (allowed.contains(effort.name)) effort,
      ], contextSize: context is int ? context : null),
    );
  }
  return result;
}
