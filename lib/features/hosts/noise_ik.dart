import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const _suite = 'Noise_IK_25519_ChaChaPoly_SHA256';
final _dhAlgorithm = X25519();
final _hash = Sha256();
final _hmac = Hmac.sha256();
final _cipher = Chacha20.poly1305Aead();

String dshBase64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');
Uint8List dshUnbase64(String text) =>
    base64Url.decode(base64Url.normalize(text));

class NoiseIkInitiator {
  NoiseIkInitiator(this.staticKey, this.hostKey, this.prologue);

  final SimpleKeyPair staticKey;
  final SimplePublicKey hostKey;
  final List<int> prologue;
  late final SimpleKeyPair _ephemeral;
  late List<int> _digest;
  late List<int> _chain;
  late SecretKey _key;
  int _nonce = 0;

  Future<Uint8List> start({List<int>? ephemeralSeed}) async {
    final name = ascii.encode(_suite);
    _digest = name.length <= 32
        ? (Uint8List(32)..setAll(0, name))
        : (await _hash.hash(name)).bytes;
    _chain = _digest;
    await _mixHash(prologue);
    await _mixHash(hostKey.bytes);
    _ephemeral = ephemeralSeed == null
        ? await _dhAlgorithm.newKeyPair()
        : await _dhAlgorithm.newKeyPairFromSeed(ephemeralSeed);
    final ephemeral = (await _ephemeral.extractPublicKey()).bytes;
    await _mixHash(ephemeral);
    await _mixKey(await _shared(_ephemeral, hostKey));
    final encryptedStatic = await _encryptHash(
      (await staticKey.extractPublicKey()).bytes,
    );
    await _mixKey(await _shared(staticKey, hostKey));
    return Uint8List.fromList([
      ...ephemeral,
      ...encryptedStatic,
      ...await _encryptHash(const []),
    ]);
  }

  Future<NoiseTransport> finish(Uint8List message) async {
    if (message.length < 48 || message.length > 65535) {
      throw const FormatException('Invalid Noise response');
    }
    final remoteEphemeral = message.sublist(0, 32);
    final remoteKey = SimplePublicKey(
      remoteEphemeral,
      type: KeyPairType.x25519,
    );
    await _mixHash(remoteEphemeral);
    await _mixKey(await _shared(_ephemeral, remoteKey));
    await _mixKey(await _shared(staticKey, remoteKey));
    final ciphertext = message.sublist(32);
    await _open(_key, _nonce++, ciphertext, _digest);
    await _mixHash(ciphertext);
    final (send, receive) = await _hkdf(_chain, const []);
    return NoiseTransport(SecretKey(send), SecretKey(receive));
  }

  Future<void> _mixHash(List<int> data) async {
    _digest = (await _hash.hash([..._digest, ...data])).bytes;
  }

  Future<void> _mixKey(List<int> input) async {
    final (chain, key) = await _hkdf(_chain, input);
    _chain = chain;
    _key = SecretKey(key);
    _nonce = 0;
  }

  Future<Uint8List> _encryptHash(List<int> data) async {
    final encrypted = await _seal(_key, _nonce++, data, _digest);
    await _mixHash(encrypted);
    return encrypted;
  }
}

class NoiseTransport {
  NoiseTransport(this._sendKey, this._receiveKey);

  final SecretKey _sendKey;
  final SecretKey _receiveKey;
  int _send = 0;
  int _receive = 0;

  Future<Uint8List> encrypt(List<int> data) =>
      _seal(_sendKey, _send++, data, const []);
  Future<Uint8List> decrypt(List<int> data) =>
      _open(_receiveKey, _receive++, data, const []);
}

Future<List<int>> _shared(SimpleKeyPair key, SimplePublicKey peer) async {
  final secret = await _dhAlgorithm.sharedSecretKey(
    keyPair: key,
    remotePublicKey: peer,
  );
  final bytes = await secret.extractBytes();
  if (bytes.every((value) => value == 0)) {
    throw const FormatException('Invalid X25519 shared secret');
  }
  return bytes;
}

Future<(List<int>, List<int>)> _hkdf(List<int> chain, List<int> input) async {
  final key = SecretKey(
    (await _hmac.calculateMac(input, secretKey: SecretKey(chain))).bytes,
  );
  final first = (await _hmac.calculateMac(const [1], secretKey: key)).bytes;
  final second = (await _hmac.calculateMac([
    ...first,
    2,
  ], secretKey: key)).bytes;
  return (first, second);
}

Uint8List _noiseNonce(int n) =>
    (ByteData(12)..setUint64(4, n, Endian.little)).buffer.asUint8List();

Future<Uint8List> _seal(
  SecretKey key,
  int n,
  List<int> data,
  List<int> aad,
) async {
  final box = await _cipher.encrypt(
    data,
    secretKey: key,
    nonce: _noiseNonce(n),
    aad: aad,
  );
  return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
}

Future<Uint8List> _open(
  SecretKey key,
  int n,
  List<int> data,
  List<int> aad,
) async {
  if (data.length < 16) throw const FormatException('Incomplete Noise message');
  final offset = data.length - 16;
  final box = SecretBox(
    data.sublist(0, offset),
    nonce: _noiseNonce(n),
    mac: Mac(data.sublist(offset)),
  );
  return Uint8List.fromList(
    await _cipher.decrypt(box, secretKey: key, aad: aad),
  );
}
