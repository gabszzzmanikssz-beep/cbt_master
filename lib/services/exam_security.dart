import 'package:flutter/services.dart';

class ExamSecurity {
  static const MethodChannel _channel = MethodChannel('com.cbtmaster.cbt_master/security');

  static Future<void> enableSecureMode() async {
    try {
      await _channel.invokeMethod('enableSecureMode');
    } catch (_) {}
  }

  static Future<void> disableSecureMode() async {
    try {
      await _channel.invokeMethod('disableSecureMode');
    } catch (_) {}
  }

  static Future<void> startLockTask() async {
    try {
      await _channel.invokeMethod('startLockTask');
    } catch (_) {}
  }

  static Future<void> stopLockTask() async {
    try {
      await _channel.invokeMethod('stopLockTask');
    } catch (_) {}
  }
}