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
  const ModelCatalog(this.endpoints, this.models, {this.isOnline = false});

  final Map<String, ModelEndpoint> endpoints;
  final Map<String, List<ModelOption>> models;
  final bool isOnline;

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
  Future<void>? _refresh;
  DateTime? _updatedAt;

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
    endpoints['opencode-go'] = ModelEndpoint.openCodeGo;
    return ModelCatalog(endpoints, {
      for (final item in core.cast<Map>())
        item['id'] as String: _parseModels(item['models'] as List? ?? const []),
    });
  }

  Future<void> refreshDirectory({bool force = false}) async {
    if (!force &&
        _updatedAt != null &&
        DateTime.now().difference(_updatedAt!) < const Duration(minutes: 15)) {
      return;
    }
    final pending = _refresh ??= _refreshDirectory();
    try {
      await pending;
    } finally {
      if (identical(_refresh, pending)) _refresh = null;
    }
  }

  Future<void> _refreshDirectory() async {
    final current = await future;
    final client = ref.read(httpClientProvider);
    final models = _download(client, Uri.https('models.dev', '/api.json'));
    final providers = _loadProviders(client);
    final modelsJson = await models;
    final providerRows = await providers;
    final updated = await Isolate.run(
      () => _mergeCatalog(current, modelsJson, providerRows),
    );
    if (ref.mounted) {
      state = AsyncData(updated);
      _updatedAt = DateTime.now();
    }
  }
}

Future<List<dynamic>?> _loadProviders(http.Client client) async {
  final rows = <dynamic>[];
  var page = 1;
  while (true) {
    final body = _decodeDirectory(
      await _download(
        client,
        Uri.https('api.openmodels.run', '/api/providers', {
          'page': '$page',
          'limit': '100',
        }),
      ),
    );
    if (body == null || body['items'] is! List) return null;
    final items = body['items'] as List;
    final pagination = body['pagination'];
    if (pagination is Map && pagination['page'] != page) return null;
    rows.addAll(items);
    final totalPages = pagination is Map ? pagination['total_pages'] : null;
    if (items.isEmpty ||
        (totalPages is int ? page >= totalPages : items.length < 100)) {
      return rows;
    }
    if (++page > 1000) return null;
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
  List<dynamic>? providerRows,
) {
  final endpoints = <String, ModelEndpoint>{};
  final models = {...current.models};
  final modelsBody = _decodeDirectory(modelsJson);
  if (providerRows == null && modelsBody == null) {
    throw const FormatException('目录暂时不可用，仍可使用内置供应商。');
  }
  if (providerRows != null) {
    for (final item in providerRows) {
      if (item case {
        'id': final String id,
        'name': final String name,
        'api_base_url': final String api,
        'compatibility': final String compat,
      }) {
        if (_isProviderBase(api) && ['openai', 'anthropic'].contains(compat)) {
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
      if (!endpoints.containsKey(id) && name is String) {
        final protocol = switch (package) {
          '@ai-sdk/anthropic' => ModelProtocol.anthropic,
          '@ai-sdk/openai' ||
          '@ai-sdk/openai-compatible' ||
          '@openrouter/ai-sdk-provider' => ModelProtocol.openai,
          _ => null,
        };
        final known = current.endpoints[id];
        final address = api is String && api.isNotEmpty ? api : known?.baseUrl;
        final compatible = protocol ?? known?.protocol;
        if (compatible != null && address != null && _isProviderBase(address)) {
          endpoints[id] = ModelEndpoint(
            id,
            name,
            address,
            compatible,
            catalogId: id,
          );
        }
      }
      final raw = item['models'];
      if (endpoints.containsKey(id) && raw is Map) {
        models[id] = _parseModels(raw.values);
      }
    }
  }
  if (endpoints.isEmpty) {
    throw const FormatException('在线目录没有返回兼容的供应商。');
  }
  if (endpoints.containsKey('deepseek')) {
    endpoints['deepseek'] = ModelEndpoint.deepSeek;
  }
  if (endpoints.containsKey('opencode-go')) {
    endpoints['opencode-go'] = ModelEndpoint.openCodeGo;
  }
  return ModelCatalog(endpoints, models, isOnline: true);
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
