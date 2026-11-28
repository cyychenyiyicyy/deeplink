import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:deeplink/features/hosts/noise_ik.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Noise IK matches an independent X25519 and ChaCha20 wire vector',
    () async {
      // Generated with Node crypto using fixed client and host key seeds.
      final x25519 = X25519();
      final client = await x25519.newKeyPairFromSeed(List.filled(32, 0x11));
      final host = await x25519.newKeyPairFromSeed(List.filled(32, 0x33));
      final initiator = NoiseIkInitiator(
        client,
        await host.extractPublicKey(),
        ascii.encode(
          'DSH-REMOTE\x00v=1\x00connection=test\x00host=host\x00client=client',
        ),
      );
      final request = await initiator.start(
        ephemeralSeed: List.filled(32, 0x22),
      );
      expect(
        dshBase64(request),
        'D6poTtKIZ7l_Smot7l34zpdOdrcBjj8iocTPJnhXDyAYAgnSLmyVvzsZjv0OOvLBIaajRk3tGL1gqZamPlW4ac1pSxHJRuLzl3WfFMeSaTZLvfVAt-DlolIAmMesAZyf',
      );
      final transport = await initiator.finish(
        dshUnbase64(
          '_y7kVgHsG2cxDHeQQEWFrmlzMe7hwfjPJBlzHB__PmtAQnHS91BzIpYYV-jK22wg',
        ),
      );
      expect(
        dshBase64(await transport.encrypt(ascii.encode('ping'))),
        'bhfN6yCiyl0xMdejxw-FrrXCeJk',
      );
      final inbound = dshUnbase64('GmKU3gOt-j_74lWsN8Cm19lmc60');
      expect(ascii.decode(await transport.decrypt(inbound)), 'pong');
      await expectLater(
        transport.decrypt(inbound),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    },
  );
}
