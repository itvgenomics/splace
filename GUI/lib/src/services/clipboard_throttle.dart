import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Flutter asks the system whether the clipboard holds text
/// (`Clipboard.hasStrings`, to offer "Paste") whenever a text field is built
/// and whenever the window comes back to the front. On Linux each question
/// is a GTK clipboard request with its own hidden window; where the
/// clipboard owner answers slowly (WSL, bridged to Windows) they piled up by
/// the thousands, the window stopped drawing and SPLACE closed. Here only one
/// question goes to the system at a time, and its answer is reused for
/// [maxAge]; copying from SPLACE (`Clipboard.setData`) forgets it.
class ClipboardCheckThrottle implements BinaryMessenger {
  ClipboardCheckThrottle(this._inner, {this.maxAge = const Duration(seconds: 2), DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final BinaryMessenger _inner;
  final Duration maxAge;
  final DateTime Function() _now;
  static const _codec = JSONMethodCodec();

  Future<ByteData?>? _inFlight;
  ByteData? _last;
  DateTime? _lastAt;

  /// Questions that reached the system (for the tests).
  int forwarded = 0;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == SystemChannels.platform.name && message != null) {
      String? method;
      try {
        method = _codec.decodeMethodCall(message).method;
      } catch (_) {
        method = null;
      }
      if (method == 'Clipboard.hasStrings') return _hasStrings(channel, message);
      if (method == 'Clipboard.setData') {
        _last = null;
        _lastAt = null;
      }
    }
    return _inner.send(channel, message);
  }

  Future<ByteData?> _hasStrings(String channel, ByteData message) {
    final at = _lastAt;
    if (_last != null && at != null && _now().difference(at) < maxAge) return Future.value(_last);
    return _inFlight ??= () async {
      forwarded++;
      try {
        final reply = await (_inner.send(channel, message) ?? Future<ByteData?>.value());
        if (reply != null) {
          _last = reply;
          _lastAt = _now();
        }
        return reply;
      } finally {
        _inFlight = null;
      }
    }();
  }

  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _inner.setMessageHandler(channel, handler);
}

/// The Flutter binding with [ClipboardCheckThrottle] (used on Linux).
class ClipboardThrottledBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() => ClipboardCheckThrottle(super.createBinaryMessenger());
}
