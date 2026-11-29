import 'package:deeplink/main.dart' as app;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('main() boots the app without throwing', (tester) async {
    // 启动顺序曾经写错（先碰 WidgetsBinding.instance、后 ensureInitialized），
    // release 包里表现为一开就黑屏。这个用例直接跑真正的 main()。
    FlutterSecureStorage.setMockInitialValues({});
    app.main();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
