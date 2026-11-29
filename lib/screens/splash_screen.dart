import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _statusText = 'Menghubungkan ke server ujian...';
  String _appName = 'CBT MASTER';
  String _schoolName = 'Exam Browser & Proctoring System';
  String _schoolLogo = '';
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  bool _isValidNetworkUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  Future<void> _initApp() async {
    setState(() {
      _hasError = false;
      _statusText = 'Memeriksa status server CBT...';
    });

    try {
      final res = await ApiService.checkServerStatus();
      if (!mounted) return;

      final data = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : <String, dynamic>{};

      if (data.isNotEmpty) {
        final appSettings = data['app_settings'] is Map
            ? Map<String, dynamic>.from(data['app_settings'] as Map)
            : data;

        setState(() {
          _appName = (appSettings['app_name'] ?? _appName).toString();
          _schoolName = (appSettings['school_name'] ?? _schoolName).toString();
          _schoolLogo = (appSettings['school_logo'] ?? '').toString();
        });

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cbt_app_settings', jsonEncode(appSettings));
      }

      if (res['status'] != true) {
        setState(() {
          _hasError = true;
          _statusText = (res['message'] ??
                  'Server CBT sedang dalam pemeliharaan.')
              .toString();
        });
        return;
      }

      final int minVersion =
          int.tryParse('${data['min_version_code'] ?? 1}') ?? 1;
      final bool forceUpdate = data['force_update'] == true;
      if (forceUpdate || AppConfig.appVersionCode < minVersion) {
        setState(() {
          _hasError = true;
          _statusText =
              'Versi aplikasi sudah usang. Silakan unduh versi terbaru dari panitia.';
        });
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('cbt_access_token') ?? '';

      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;

      if (token.isNotEmpty) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
        );
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _statusText =
            'Gagal terhubung ke server. Periksa koneksi internet Anda.';
      });
    }
  }

  Widget _wrapSafeContext(BuildContext context, Widget child) {
    final localized = Localizations.override(
      context: context,
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: child,
    );
    if (Overlay.maybeOf(context) != null) {
      return localized;
    }
    return Overlay(
      initialEntries: [
        OverlayEntry(builder: (_) => localized),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = Scaffold(
      backgroundColor: AppConfig.primaryColor,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 56).clamp(0.0, double.infinity),
                ),
                child: IntrinsicHeight(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Spacer(),
                      Container(
                        width: 88,
                        height: 88,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.15),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: _isValidNetworkUrl(_schoolLogo)
                            ? Image.network(
                                _schoolLogo,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.shield_rounded,
                                  size: 46,
                                  color: AppConfig.primaryColor,
                                ),
                              )
                            : const Icon(
                                Icons.shield_rounded,
                                size: 46,
                                color: AppConfig.primaryColor,
                              ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        _appName.toUpperCase(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _schoolName,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 13.5,
                        ),
                      ),
                      const Spacer(),
                      if (!_hasError) ...[
                        const CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 3,
                        ),
                        const SizedBox(height: 16),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _statusText,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13),
                          ),
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: _initApp,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: AppConfig.primaryColor,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text(
                            'Coba Lagi',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                      if (!_hasError)
                        Text(
                          _statusText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.9),
                            fontSize: 13,
                          ),
                        ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    return _wrapSafeContext(context, screen);
  }
}
