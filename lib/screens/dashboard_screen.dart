import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import 'detail_exam_screen.dart';
import 'login_screen.dart';

typedef JsonMap = Map<String, dynamic>;

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  bool _isLoading = true;
  String? _errorMsg;

  Map<String, dynamic> _appSettings = {};
  Map<String, dynamic> _profile = {};
  List<JsonMap> _activeExams = [];
  List<JsonMap> _upcomingExams = [];
  List<JsonMap> _examHistory = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadCachedData().then((_) => _fetchDashboard());
  }

  bool _isValidNetworkUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  List<JsonMap> _toSafeMapList(dynamic rawList) {
    if (rawList is! List) return [];
    final result = <JsonMap>[];
    for (final item in rawList) {
      if (item is Map) {
        result.add(Map<String, dynamic>.from(item));
      }
    }
    return result;
  }

  Future<void> _loadCachedData() async {
    final prefs = await SharedPreferences.getInstance();
    final cachedProfile = prefs.getString('cbt_profile') ?? '';
    final cachedSettings = prefs.getString('cbt_app_settings') ?? '';

    if (mounted) {
      setState(() {
        if (cachedProfile.isNotEmpty) {
          try {
            final decoded = jsonDecode(cachedProfile);
            if (decoded is Map) {
              _profile = Map<String, dynamic>.from(decoded);
            }
          } catch (_) {}
        }
        if (cachedSettings.isNotEmpty) {
          try {
            final decoded = jsonDecode(cachedSettings);
            if (decoded is Map) {
              _appSettings = Map<String, dynamic>.from(decoded);
            }
          } catch (_) {}
        }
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

      final int code = int.tryParse('${res['code'] ?? 200}') ?? 200;
      if (code == 401 || code == 403) {
        await _forceLogout(
          message: (res['message'] ?? 'Sesi berakhir. Silakan login kembali.')
              .toString(),
        );
        return;
      }

      if (res['status'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);

        final settings = data['app_settings'] is Map
            ? Map<String, dynamic>.from(data['app_settings'] as Map)
            : _appSettings;
        final prof = data['profile'] is Map
            ? Map<String, dynamic>.from(data['profile'] as Map)
            : _profile;

        final parsedActive = _toSafeMapList(
            data['active_exams'] ?? data['ujian_aktif']);
        final parsedUpcoming = _toSafeMapList(
            data['upcoming_exams'] ?? data['ujian_mendatang']);
        final parsedHistory = _toSafeMapList(
            data['exam_history'] ?? data['riwayat']);

        final prefs = await SharedPreferences.getInstance();
        if (prof.isNotEmpty) {
          await prefs.setString('cbt_profile', jsonEncode(prof));
        }
        if (settings.isNotEmpty) {
          await prefs.setString('cbt_app_settings', jsonEncode(settings));
        }

        if (!mounted) return;
        setState(() {
          _appSettings = settings;
          _profile = prof;
          _activeExams = parsedActive;
          _upcomingExams = parsedUpcoming;
          _examHistory = parsedHistory;
          _isLoading = false;
        });
      } else {
        setState(() {
          _errorMsg =
              (res['message'] ?? 'Gagal memuat jadwal ujian.').toString();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'Terjadi gangguan jaringan saat memuat dashboard.';
        _isLoading = false;
      });
    }
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Keluar Akun?',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: const Text(
          'Anda akan keluar dari sesi ujian di perangkat ini. Pastikan tidak ada ujian yang sedang berlangsung.',
          style: TextStyle(fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConfig.dangerColor,
              foregroundColor: Colors.white,
            ),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await _forceLogout();
    }
  }

  Future<void> _forceLogout({String? message}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('cbt_access_token');
    await prefs.remove('cbt_profile');
    await prefs.remove('cbt_profile_json');

    if (!mounted) return;
    if (message != null && message.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppConfig.dangerColor,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  String _formatShortTime(String rawTime) {
    if (rawTime.length >= 5) {
      return rawTime.substring(0, 5);
    }
    return rawTime;
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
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
    final schoolName =
        (_appSettings['school_name'] ?? 'Garuda CBT').toString();
    final appName = (_appSettings['app_name'] ?? 'CBT Master').toString();
    final tp = (_appSettings['tahun_pelajaran'] ?? '-').toString();
    final smt = (_appSettings['semester'] ?? '-').toString();

    final screen = Scaffold(
      backgroundColor: AppConfig.bgColor,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0.5,
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              appName,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppConfig.textMain,
              ),
            ),
            Text(
              '$schoolName • TP $tp ($smt)',
              style: const TextStyle(
                fontSize: 11.5,
                color: AppConfig.textMuted,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _isLoading ? null : _fetchDashboard,
            icon: const Icon(Icons.refresh_rounded, color: AppConfig.textMain),
          ),
          IconButton(
            tooltip: 'Keluar',
            onPressed: _confirmLogout,
            icon:
                const Icon(Icons.logout_rounded, color: AppConfig.dangerColor),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _fetchDashboard,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildProfileCard(),
            const SizedBox(height: 16),
            Material(
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: AppConfig.borderColor),
              ),
              clipBehavior: Clip.antiAlias,
              child: TabBar(
                controller: _tabController,
                labelColor: AppConfig.primaryColor,
                unselectedLabelColor: AppConfig.textMuted,
                indicatorColor: AppConfig.primaryColor,
                indicatorWeight: 3,
                labelStyle: const TextStyle(
                  inherit: true,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
                unselectedLabelStyle: const TextStyle(
                  inherit: true,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
                onTap: (_) => setState(() {}),
                tabs: [
                  Tab(text: 'Aktif (${_activeExams.length})'),
                  Tab(text: 'Mendatang (${_upcomingExams.length})'),
                  Tab(text: 'Riwayat (${_examHistory.length})'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (_isLoading && _activeExams.isEmpty && _upcomingExams.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_errorMsg != null)
              _buildErrorCard()
            else
              _buildSelectedTabContent(),
          ],
        ),
      ),
    );

    return _wrapSafeContext(context, screen);
  }

  Widget _buildProfileCard() {
    final nama = (_profile['nama'] ?? 'Peserta Ujian').toString();
    final noPeserta = (_profile['nomor_peserta'] ?? '-').toString();
    final nis = (_profile['nis'] ?? '-').toString();
    final kelas = (_profile['nama_kelas'] ?? '-').toString();
    final ruang = (_profile['nama_ruang'] ?? '-').toString();
    final sesi = (_profile['nama_sesi'] ?? '-').toString();
    final sesiMulai =
        _formatShortTime((_profile['sesi_mulai'] ?? '00:00').toString());
    final sesiAkhir =
        _formatShortTime((_profile['sesi_akhir'] ?? '23:59').toString());
    final fotoUrl = (_profile['foto'] ?? '').toString();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppConfig.primaryColor, AppConfig.primaryDark],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppConfig.primaryColor.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: Colors.white.withValues(alpha: 0.2),
                child: ClipOval(
                  child: _isValidNetworkUrl(fotoUrl)
                      ? Image.network(
                          fotoUrl,
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.person_rounded,
                            size: 32,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.person_rounded,
                          size: 32,
                          color: Colors.white,
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nama,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'No. Peserta: $noPeserta • NIS: $nis',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Kelas: $kelas',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.meeting_room_outlined,
                    color: Colors.white, size: 17),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Ruang: $ruang',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.access_time_rounded,
                    color: Colors.white, size: 17),
                const SizedBox(width: 6),
                Text(
                  '$sesi ($sesiMulai - $sesiAkhir)',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConfig.borderColor),
      ),
      child: Column(
        children: [
          const Icon(Icons.wifi_off_rounded,
              size: 40, color: AppConfig.dangerColor),
          const SizedBox(height: 10),
          Text(
            _errorMsg!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, color: AppConfig.textMain),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: _fetchDashboard,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConfig.primaryColor,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Coba Lagi'),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedTabContent() {
    if (_tabController.index == 0) {
      if (_activeExams.isEmpty) {
        return _buildEmptyState(
          Icons.event_available_rounded,
          'Tidak ada jadwal ujian aktif hari ini.',
        );
      }
      return Column(
        children: _activeExams
            .map((item) => _buildExamCard(item, category: 'ACTIVE'))
            .toList(),
      );
    } else if (_tabController.index == 1) {
      if (_upcomingExams.isEmpty) {
        return _buildEmptyState(
          Icons.calendar_month_outlined,
          'Belum ada jadwal ujian mendatang.',
        );
      }
      return Column(
        children: _upcomingExams
            .map((item) => _buildExamCard(item, category: 'UPCOMING'))
            .toList(),
      );
    } else {
      if (_examHistory.isEmpty) {
        return _buildEmptyState(
          Icons.history_rounded,
          'Belum ada riwayat ujian yang selesai.',
        );
      }
      return Column(
        children: _examHistory
            .map((item) => _buildExamCard(item, category: 'HISTORY'))
            .toList(),
      );
    }
  }

  Widget _buildEmptyState(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConfig.borderColor),
      ),
      child: Column(
        children: [
          Icon(icon, size: 42, color: AppConfig.textMuted),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, color: AppConfig.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildExamCard(Map<String, dynamic> item, {required String category}) {
    final int idJadwal = int.tryParse('${item['id_jadwal'] ?? 0}') ?? 0;
    final mapel =
        (item['nama_mapel'] ?? item['mapel'] ?? 'Mata Pelajaran').toString();
    final jenis =
        (item['jenis_ujian'] ?? item['nama_ujian'] ?? 'Ujian').toString();
    final kodeBank = (item['kode_bank'] ?? '-').toString();
    final durasi = '${item['durasi_menit'] ?? item['durasi'] ?? 0} Menit';
    final jmlSoal = '${item['jumlah_soal'] ?? 0} Soal';
    final tglMulai = (item['tgl_mulai'] ?? '-').toString();
    final jamKe = '${item['jam_ke'] ?? 1}';
    final statusUjian = (item['status_ujian'] ?? 'BELUM_MULAI').toString();
    final wajibToken = item['wajib_token'] == true;
    final bool canStart = item['can_start'] != false;
    final String lockReason = (item['lock_reason'] ?? '').toString();

    final bool isInProgress = statusUjian == 'SEDANG_DIKERJAKAN';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isInProgress ? AppConfig.warningColor : AppConfig.borderColor,
          width: isInProgress ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppConfig.primarySoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  jenis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppConfig.primaryColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (wajibToken && category == 'ACTIVE')
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.vpn_key_rounded,
                          size: 12, color: Color(0xFFB45309)),
                      SizedBox(width: 4),
                      Text(
                        'Token',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFB45309),
                        ),
                      ),
                    ],
                  ),
                ),
              const Spacer(),
              Text(
                'Jam ke-$jamKe',
                style:
                    const TextStyle(fontSize: 12, color: AppConfig.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            mapel,
            style: const TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: AppConfig.textMain,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Kode Bank: $kodeBank • Tanggal: $tglMulai',
            style: const TextStyle(fontSize: 12, color: AppConfig.textMuted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.timer_outlined,
                  size: 16, color: AppConfig.textMuted),
              const SizedBox(width: 4),
              Text(durasi,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppConfig.textMain)),
              const SizedBox(width: 16),
              const Icon(Icons.format_list_numbered_rounded,
                  size: 16, color: AppConfig.textMuted),
              const SizedBox(width: 4),
              Text(jmlSoal,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppConfig.textMain)),
            ],
          ),
          if (category == 'ACTIVE') ...[
            const SizedBox(height: 14),
            if (!canStart && lockReason.isNotEmpty)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lock_clock_rounded,
                        size: 17, color: AppConfig.dangerColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        lockReason,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppConfig.dangerColor,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton.icon(
                  onPressed: idJadwal > 0
                      ? () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  DetailExamScreen(idJadwal: idJadwal),
                            ),
                          ).then((_) => _fetchDashboard());
                        }
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isInProgress
                        ? AppConfig.warningColor
                        : AppConfig.primaryColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: Icon(
                    isInProgress
                        ? Icons.play_circle_fill_rounded
                        : Icons.arrow_forward_rounded,
                    size: 19,
                  ),
                  label: Text(
                    isInProgress ? 'Lanjutkan Ujian' : 'Kerjakan Ujian',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                ),
              ),
          ] else if (category == 'HISTORY') ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: statusUjian == 'SELESAI'
                    ? const Color(0xFFECFDF5)
                    : AppConfig.bgColor,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                statusUjian == 'SELESAI'
                    ? 'Selesai dikerjakan${item['waktu_selesai_siswa'] != null ? ' • ${item['waktu_selesai_siswa']}' : ''}'
                    : 'Jadwal telah berakhir',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: statusUjian == 'SELESAI'
                      ? AppConfig.successColor
                      : AppConfig.textMuted,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
