import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/services/clipboard_throttle.dart';

/// Answers `Clipboard.hasStrings` only when [release] is called, like a slow
/// clipboard owner.
class _SlowMessenger implements BinaryMessenger {
  final pending = <Completer<ByteData?>>[];
  final other = <String>[];

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final call = const JSONMethodCodec().decodeMethodCall(message);
    if (call.method != 'Clipboard.hasStrings') {
      other.add(call.method);
      return Future.value();
    }
    final c = Completer<ByteData?>();
    pending.add(c);
    return c.future;
  }

  void release(bool value) {
    for (final c in pending) {
      c.complete(const JSONMethodCodec().encodeSuccessEnvelope({'value': value}));
    }
    pending.clear();
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) async {}

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}
}

ByteData _call(String method, [Object? args]) => const JSONMethodCodec().encodeMethodCall(MethodCall(method, args));

bool _value(ByteData? reply) => (const JSONMethodCodec().decodeEnvelope(reply!) as Map)['value'] as bool;

void main() {
  test('many clipboard questions at once reach the system once, and all get the answer', () async {
    final slow = _SlowMessenger();
    final throttle = ClipboardCheckThrottle(slow);
    final replies = [for (var i = 0; i < 200; i++) throttle.send('flutter/platform', _call('Clipboard.hasStrings', 'text/plain'))!];
    expect(slow.pending, hasLength(1));
    slow.release(true);
    final values = await Future.wait(replies);
    expect(values.map(_value), everyElement(isTrue));
    expect(throttle.forwarded, 1);
  });

  test('the answer is reused for maxAge, then asked again; copying forgets it', () async {
    var now = DateTime(2026);
    final slow = _SlowMessenger();
    final throttle = ClipboardCheckThrottle(slow, now: () => now);
    Future<bool> ask() async {
      final f = throttle.send('flutter/platform', _call('Clipboard.hasStrings', 'text/plain'))!;
      await Future<void>.delayed(Duration.zero);
      slow.release(false);
      return _value(await f);
    }

    expect(await ask(), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(await ask(), isFalse);
    expect(throttle.forwarded, 1);
    now = now.add(const Duration(seconds: 2));
    await ask();
    expect(throttle.forwarded, 2);
    await throttle.send('flutter/platform', _call('Clipboard.setData', {'text': 'x'}));
    expect(slow.other, ['Clipboard.setData']);
    await ask();
    expect(throttle.forwarded, 3);
  });
}
