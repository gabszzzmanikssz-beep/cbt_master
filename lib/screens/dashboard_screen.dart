import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import 'detail_exam_screen.dart';
import 'login_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _isLoading = true;
  String? _errorMsg;
  Map<String, dynamic> _profile = {};
  List<dynamic> _ujianAktif = [];
  List<dynamic> _ujianMendatang = [];
  List<dynamic> _riwayat = [];

  @override
  void initState() {
    super.initState();
    _loadLocalProfile();
    _fetchDashboard();
  }

  Future<void> _loadLocalProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('cbt_profile_json');
    if (raw != null && raw.isNotEmpty && mounted) {
      setState(() {
        _profile = jsonDecode(raw) as Map<String, dynamic>;
      });
    }
  }

  Future<void> _fetchDashboard() async {
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });

    try {
      final res = await ApiService.getDashboard();
      if (!mounted) return;

      if (res['status'] == true && res['data'] != null) {
        final data = res['data'] as Map<String, dynamic>;
        setState(() {
          if (data['profile'] != null) {
            _profile = data['profile'] as Map<String, dynamic>;
          }
          _ujianAktif = (data['ujian_aktif'] as List<dynamic>?) ?? [];
          _ujianMendatang = (data['ujian_mendatang'] as List<dynamic>?) ?? [];
          _riwayat = (data['riwayat'] as List<dynamic>?) ?? [];
          _isLoading = false;
        });
      } else {
        if ((res['message'] ?? '').toString().toLowerCase().contains('token') ||
            (res['message'] ?? '').toString().toLowerCase().contains('sesi')) {
          await _logout();
          return;
        }
        setState(() {
          _errorMsg = res['message'] ?? 'Gagal memuat jadwal ujian.';
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'Koneksi terputus saat memuat dashboard.';
        _isLoading = false;
      });
    }
  }

  Future<void> _logout() async {
    await ApiService.logoutLocal();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final nama = _profile['nama'] ?? 'Peserta Ujian';
    final kelas = _profile['nama_kelas'] ?? _profile['kelas'] ?? '-';
    final noPeserta = _profile['nomor_peserta'] ?? _profile['username'] ?? '-';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text(
          'CBT Master',
          style: TextStyle(fontWeight: FontWeight.w800, color: AppConfig.textMain, fontSize: 18),
        ),
        actions: [
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _fetchDashboard,
            icon: const Icon(Icons.refresh_rounded, color: AppConfig.textMain),
          ),
          IconButton(
            tooltip: 'Keluar',
            onPressed: _logout,
            icon: const Icon(Icons.logout_rounded, color: AppConfig.dangerColor),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _fetchDashboard,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            // Kartu Profil Peserta
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppConfig.primaryColor, AppConfig.primaryDark],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: Colors.white.withValues(alpha: 0.2),
                    child: const Icon(Icons.person_rounded, color: Colors.white, size: 30),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          nama.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Kelas: $kelas  •  No: $noPeserta',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.88),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_errorMsg != null)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppConfig.dangerColor.withValues(alpha: 0.4)),
                ),
                child: Column(
                  children: [
                    Text(_errorMsg!, style: const TextStyle(color: AppConfig.dangerColor)),
                    const SizedBox(height: 10),
                    ElevatedButton(onPressed: _fetchDashboard, child: const Text('Muat Ulang')),
                  ],
                ),
              )
            else ...[
              _buildSectionTitle('Ujian Aktif Hari Ini', _ujianAktif.length, AppConfig.successColor),
              const SizedBox(height: 10),
              if (_ujianAktif.isEmpty)
                _buildEmptyBox('Tidak ada jadwal ujian yang sedang aktif saat ini.')
              else
                ..._ujianAktif.map((item) => _buildExamCard(item as Map<String, dynamic>, isActive: true)),

              const SizedBox(height: 22),
              _buildSectionTitle('Jadwal Mendatang', _ujianMendatang.length, AppConfig.warningColor),
              const SizedBox(height: 10),
              if (_ujianMendatang.isEmpty)
                _buildEmptyBox('Belum ada jadwal ujian mendatang.')
              else
                ..._ujianMendatang.map((item) => _buildExamCard(item as Map<String, dynamic>, isActive: false)),

              const SizedBox(height: 22),
              _buildSectionTitle('Riwayat Ujian Selesai', _riwayat.length, AppConfig.textMuted),
              const SizedBox(height: 10),
              if (_riwayat.isEmpty)
                _buildEmptyBox('Belum ada riwayat ujian yang diselesaikan.')
              else
                ..._riwayat.map((item) => _buildHistoryCard(item as Map<String, dynamic>)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title, int count, Color badgeColor) {
    return Row(
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppConfig.textMain),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '$count',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: badgeColor),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyBox(String text) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConfig.borderColor),
      ),
      child: Text(text, style: const TextStyle(fontSize: 13, color: AppConfig.textMuted)),
    );
  }

  Widget _buildExamCard(Map<String, dynamic> item, {required bool isActive}) {
    final int idJadwal = int.tryParse('${item['id_jadwal'] ?? 0}') ?? 0;
    final String mapel = (item['nama_mapel'] ?? item['mapel'] ?? 'Mata Pelajaran').toString();
    final String jenis = (item['nama_ujian'] ?? item['jenis_ujian'] ?? 'Ujian CBT').toString();
    final String durasi = '${item['durasi'] ?? item['lama_ujian'] ?? 60} Menit';
    final String statusText = (item['status_pengerjaan'] ?? (isActive ? 'Siap Dikerjakan' : 'Belum Mulai')).toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isActive ? AppConfig.primaryColor.withValues(alpha: 0.35) : AppConfig.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppConfig.primarySoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  jenis,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppConfig.primaryColor),
                ),
              ),
              const Spacer(),
              Text(
                durasi,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppConfig.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            mapel,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppConfig.textMain),
          ),
          const SizedBox(height: 6),
          Text(
            'Status: $statusText',
            style: const TextStyle(fontSize: 12.5, color: AppConfig.textMuted),
          ),
          if (isActive) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => DetailExamScreen(idJadwal: idJadwal)),
                  ).then((_) => _fetchDashboard());
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConfig.primaryColor,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text('Buka & Kerjakan Ujian', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHistoryCard(Map<String, dynamic> item) {
    final String mapel = (item['nama_mapel'] ?? item['mapel'] ?? 'Mata Pelajaran').toString();
    final String nilai = (item['nilai'] ?? 'Selesai').toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConfig.borderColor),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded, color: AppConfig.successColor, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              mapel,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppConfig.textMain),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppConfig.bgColor,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppConfig.borderColor),
            ),
            child: Text(
              nilai,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppConfig.textMain),
            ),
          ),
        ],
      ),
    );
  }
}