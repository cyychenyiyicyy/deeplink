import 'dart:io';

import 'package:deeplink/app_info.dart';
import 'package:deeplink/features/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('version compare follows semver', () {
    expect(normalizeVersion('v0.2.0-dev.9+10'), '0.2.0-dev.9');
    expect(isNewer('0.2.0', '0.2.0-dev.9'), isTrue);
    expect(isNewer('0.2.0-dev.10', '0.2.0-dev.9'), isTrue);
    expect(isNewer('0.2.0-dev.9', '0.2.0-dev.10'), isFalse);
    expect(isNewer('0.2.0-dev.9', '0.2.0-dev.9'), isFalse);
    expect(isNewer('0.2.1', '0.2.0'), isTrue);
    expect(isNewer('0.2.0', '0.3.0'), isFalse);
    expect(isNewer('1.0.0', '0.9.9'), isTrue);
    expect(isNewer('0.2.0-dev.9', '0.2.0'), isFalse);
    expect(isNewer('junk', '0.2.0'), isNull);
  });

  test('appVersion matches pubspec', () {
    final text = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*(\S+)',
      multiLine: true,
    ).firstMatch(text);
    expect(match, isNotNull, reason: 'pubspec.yaml 里没有 version:');
    expect(appVersion, match!.group(1));
  });
}
