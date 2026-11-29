import 'dart:async';
import 'package:webview_flutter/webview_flutter.dart';

class ByethostHelper {
  static String? cachedCookie;
  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  /// Membuka URL di WebView latar belakang agar aes.js menghasilkan cookie __test
  static Future<String> getBypassCookie(String baseUrl) async {
    if (cachedCookie != null && cachedCookie!.contains('__test=')) {
      return cachedCookie!;
    }

    final completer = Completer<String>();
    late final WebViewController controller;

    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(userAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (String url) async {
            final rawCookie = await controller
                .runJavaScriptReturningResult('document.cookie');
            final cleanCookie = rawCookie.toString().replaceAll('"', '');

            if (cleanCookie.contains('__test=') && !completer.isCompleted) {
              cachedCookie = cleanCookie;
              completer.complete(cleanCookie);
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(baseUrl));

    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => cachedCookie ?? '',
    );
  }

  /// Header siap pakai untuk setiap request http.get / http.post ke API
  static Future> getHeaders(String baseUrl) async {
    final cookie = await getBypassCookie(baseUrl);
    return {
      'Accept': 'application/json',
      'User-Agent': userAgent,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
  }
}
