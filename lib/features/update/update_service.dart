import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../app_info.dart';

/// 一个可以安装的版本。
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.version,
    required this.url,
    required this.notes,
    required this.preview,
    required this.publishedAt,
  });

  final String tag;
  final String version;
  final String url;
  final String notes;

  /// `-dev.N` 这类预览版。
  final bool preview;
  final DateTime? publishedAt;

  String get label => preview ? '$version（预览）' : version;
}

/// GitHub Releases 检查更新。
///
/// 只看 `cyychenyiyicyy/deeplink` 的公开 Release：`--prerelease` 的 tag 带
/// `-dev.N`，正式版没有后缀。默认只认正式版；打开「预览版本」后连 dev 一起比。
class UpdateService {
  UpdateService(this._http);

  final http.Client _http;
  static const repo = 'cyychenyiyicyy/deeplink';

  /// 最近一次检查的结果；null 表示没有比当前更新的。
  Future<AppRelease?> latest({required bool includePreview}) async {
    final response = await _http
        .get(
          Uri.https('api.github.com', '/repos/$repo/releases', {
            'per_page': '30',
          }),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Deeplink/$appVersion',
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw UpdateException('检查更新失败（HTTP ${response.statusCode}）');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) throw const UpdateException('更新接口返回了无效数据。');
    AppRelease? best;
    for (final item in decoded.whereType<Map>()) {
      if (item['draft'] == true) continue;
      final tag = item['tag_name'];
      final url = item['html_url'];
      if (tag is! String || url is! String) continue;
      final version = normalizeVersion(tag);
      final preview = version.contains('-');
      if (preview && !includePreview) continue;
      if (isNewer(version, appVersion) != true) continue;
      final published = item['published_at'];
      final release = AppRelease(
        tag: tag,
        version: version,
        url: url,
        notes: item['body'] is String ? item['body'] as String : '',
        preview: preview,
        publishedAt: published is String ? DateTime.tryParse(published) : null,
      );
      if (best == null || isNewer(release.version, best.version) == true) {
        best = release;
      }
    }
    return best;
  }
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
}

/// `v0.2.0-dev.9+10` → `0.2.0-dev.9`。
String normalizeVersion(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final plus = value.indexOf('+');
  if (plus >= 0) value = value.substring(0, plus);
  return value;
}

/// 语义化比较：返回 true 表示 [candidate] 比 [current] 新。
///
/// 规则与 semver 一致：先比数字段，再比预发布（有预发布 < 没有），
/// 预发布内部逐段比较（`dev.9` < `dev.10`）。
bool? isNewer(String candidate, String current) {
  final a = _parse(candidate);
  final b = _parse(current);
  if (a == null || b == null) return null;
  for (var i = 0; i < 3; i++) {
    if (a.numbers[i] != b.numbers[i]) {
      return a.numbers[i] > b.numbers[i];
    }
  }
  if (a.pre == null && b.pre == null) return false;
  if (a.pre == null) return true;
  if (b.pre == null) return false;
  final length = a.pre!.length > b.pre!.length ? a.pre!.length : b.pre!.length;
  for (var i = 0; i < length; i++) {
    if (i >= a.pre!.length) return false;
    if (i >= b.pre!.length) return true;
    final left = a.pre![i];
    final right = b.pre![i];
    final leftNumber = int.tryParse(left);
    final rightNumber = int.tryParse(right);
    if (leftNumber != null && rightNumber != null) {
      if (leftNumber != rightNumber) return leftNumber > rightNumber;
      continue;
    }
    final compared = left.compareTo(right);
    if (compared != 0) return compared > 0;
  }
  return false;
}

({List<int> numbers, List<String>? pre})? _parse(String raw) {
  final value = normalizeVersion(raw);
  if (value.isEmpty) return null;
  final dash = value.indexOf('-');
  final base = dash >= 0 ? value.substring(0, dash) : value;
  final pre = dash >= 0 ? value.substring(dash + 1) : null;
  final parts = base.split('.');
  if (parts.length != 3) return null;
  final numbers = <int>[];
  for (final part in parts) {
    final number = int.tryParse(part);
    if (number == null) return null;
    numbers.add(number);
  }
  return (
    numbers: numbers,
    pre: pre == null || pre.isEmpty ? null : pre.split('.'),
  );
}
