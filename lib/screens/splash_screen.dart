import 'package:material_ui/material_ui.dart';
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
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    setState(() {
      _hasError = false;
      _statusText = 'Memeriksa status server CBT...';
    });

    try {
      final res = await ApiService.checkServerStatus();
      if (!mounted) return;

      if (res['status'] != true) {
        setState(() {
          _hasError = true;
          _statusText = res['message'] ?? 'Server CBT sedang dalam pemeliharaan.';
        });
        return;
      }

      final data = res['data'] as Map<String, dynamic>? ?? {};
      final int minVersion = int.tryParse('${data['min_version_code'] ?? 1}') ?? 1;
      if (AppConfig.appVersionCode < minVersion) {
        setState(() {
          _hasError = true;
          _statusText = 'Versi aplikasi sudah usang. Silakan unduh versi terbaru dari panitia.';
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
        _statusText = 'Gagal terhubung ke server. Periksa koneksi internet Anda.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConfig.primaryColor,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              Container(
                width: 84,
                height: 84,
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
                child: const Icon(
                  Icons.shield_rounded,
                  size: 46,
                  color: AppConfig.primaryColor,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'CBT MASTER',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Exam Browser & Proctoring System',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              if (!_hasError) ...[
                const CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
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
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: _initApp,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppConfig.primaryColor,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Coba Lagi', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
              if (!_hasError)
                Text(
                  _statusText,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 13),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}