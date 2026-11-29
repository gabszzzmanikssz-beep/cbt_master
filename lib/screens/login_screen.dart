import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import 'dashboard_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _obscurePass = true;
  bool _isLoading = false;
  String _deviceInfoText = 'Memuat ID perangkat...';
  String _schoolName = 'Masuk Ruang Ujian';
  String _schoolLogo = '';

  @override
  void initState() {
    super.initState();
    _loadDeviceAndBranding();
  }

  Future<void> _loadDeviceAndBranding() async {
    final prefs = await SharedPreferences.getInstance();
    final cachedSettingsRaw = prefs.getString('cbt_app_settings') ?? '';
    if (cachedSettingsRaw.isNotEmpty) {
      try {
        final settings = jsonDecode(cachedSettingsRaw) as Map<String, dynamic>;
        if (mounted) {
          setState(() {
            _schoolName =
                (settings['school_name'] ?? 'Masuk Ruang Ujian').toString();
            _schoolLogo = (settings['school_logo'] ?? '').toString();
          });
        }
      } catch (_) {}
    }

    final dev = await ApiService.getDeviceIdentity();
    if (!mounted) return;
    setState(() {
      _deviceInfoText = '${dev['device_model']} • ID: ${dev['device_id']}';
    });
  }

  Future<void> _handleLogin() async {
    final username = _userController.text.trim();
    final password = _passController.text;

    if (username.isEmpty || password.isEmpty) {
      _showSnack('Nomor peserta / username dan password wajib diisi.',
          isError: true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      final res = await ApiService.login(username, password);
      if (!mounted) return;

      if (res['status'] == true) {
        final data = res['data'] is Map
            ? Map<String, dynamic>.from(res['data'] as Map)
            : <String, dynamic>{};

        final prefs = await SharedPreferences.getInstance();
        final accessToken =
            (data['access_token'] ?? data['token'] ?? '').toString();
        if (accessToken.isNotEmpty) {
          await prefs.setString('cbt_access_token', accessToken);
        }
        if (data['profile'] is Map) {
          await prefs.setString('cbt_profile', jsonEncode(data['profile']));
        }
        if (data['app_settings'] is Map) {
          await prefs.setString(
              'cbt_app_settings', jsonEncode(data['app_settings']));
        }

        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
        );
      } else {
        _showSnack(
          (res['message'] ?? 'Login gagal. Periksa akun atau perangkat Anda.')
              .toString(),
          isError: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack('Gagal terhubung ke server CBT. Coba beberapa saat lagi.',
          isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor:
            isError ? AppConfig.dangerColor : AppConfig.successColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  InputDecoration _buildInputDecoration({
    required String hintText,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    const borderSide = BorderSide(color: AppConfig.borderColor, width: 1);
    const focusedBorderSide =
        BorderSide(color: AppConfig.primaryColor, width: 1.5);
    final radius = BorderRadius.circular(12);

    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(
        inherit: true,
        fontSize: 14,
        color: AppConfig.textMuted,
      ),
      prefixIcon: Icon(prefixIcon, color: AppConfig.textMuted),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: AppConfig.bgColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: borderSide,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: borderSide,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: focusedBorderSide,
      ),
    );
  }

  @override
  void dispose() {
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Scaffold(
      backgroundColor: AppConfig.bgColor,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 72,
                    height: 72,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppConfig.primarySoft,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: _schoolLogo.isNotEmpty
                        ? Image.network(
                            _schoolLogo,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.school_rounded,
                              size: 36,
                              color: AppConfig.primaryColor,
                            ),
                          )
                        : const Icon(
                            Icons.school_rounded,
                            size: 36,
                            color: AppConfig.primaryColor,
                          ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  _schoolName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: AppConfig.textMain,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Gunakan Nomor Peserta / Username & Password kartu ujian Anda',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppConfig.textMuted),
                ),
                const SizedBox(height: 28),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppConfig.borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Nomor Peserta / Username',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppConfig.textMain,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _userController,
                        textInputAction: TextInputAction.next,
                        magnifierConfiguration:
                            TextMagnifierConfiguration.disabled,
                        style: const TextStyle(
                          inherit: true,
                          fontSize: 15,
                          color: AppConfig.textMain,
                        ),
                        decoration: _buildInputDecoration(
                          hintText: 'Contoh: 20260012',
                          prefixIcon: Icons.person_outline_rounded,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Password',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppConfig.textMain,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _passController,
                        obscureText: _obscurePass,
                        onSubmitted: (_) => _handleLogin(),
                        magnifierConfiguration:
                            TextMagnifierConfiguration.disabled,
                        style: const TextStyle(
                          inherit: true,
                          fontSize: 15,
                          color: AppConfig.textMain,
                        ),
                        decoration: _buildInputDecoration(
                          hintText: 'Masukkan password',
                          prefixIcon: Icons.lock_outline_rounded,
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              color: AppConfig.textMuted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          onPressed: _isLoading ? null : _handleLogin,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppConfig.primaryColor,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: _isLoading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                      color: Colors.white, strokeWidth: 2.5),
                                )
                              : const Text(
                                  'Masuk Sekarang',
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppConfig.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.phonelink_lock_rounded,
                          size: 18, color: AppConfig.primaryColor),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _deviceInfoText,
                          style: const TextStyle(
                              fontSize: 11.5, color: AppConfig.primaryDark),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final withLocalizations = Localizations.override(
      context: context,
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: content,
    );

    if (Overlay.maybeOf(context) != null) {
      return withLocalizations;
    }

    return Overlay(
      initialEntries: [
        OverlayEntry(builder: (_) => withLocalizations),
      ],
    );
  }
}
