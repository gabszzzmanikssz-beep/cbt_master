import 'dart:async';
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import '../services/exam_security.dart';
import 'exam_screen.dart';

class DetailExamScreen extends StatefulWidget {
  final int idJadwal;
  const DetailExamScreen({super.key, required this.idJadwal});

  @override
  State<DetailExamScreen> createState() => _DetailExamScreenState();
}

class _DetailExamScreenState extends State<DetailExamScreen> {
  final _tokenController = TextEditingController();
  bool _isLoading = true;
  bool _isStarting = false;
  bool _agreedRules = false;
  String? _errorMsg;
  Map<String, dynamic> _detail = {};
  Timer? _verifyPollTimer;

  @override
  void initState() {
    super.initState();
    _fetchDetail();
  }

  Future<void> _fetchDetail({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _errorMsg = null;
      });
    }

    try {
      final res = await ApiService.getDetailUjian(widget.idJadwal);
      if (!mounted) return;

      if (res['status'] == true && res['data'] is Map) {
        setState(() {
          _detail = Map<String, dynamic>.from(res['data'] as Map);
          _isLoading = false;
          _errorMsg = null;
        });
        _manageVerifyPolling();
      } else if (!silent) {
        setState(() {
          _errorMsg =
              (res['message'] ?? 'Gagal memuat detail ujian.').toString();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted || silent) return;
      setState(() {
        _errorMsg = 'Terjadi gangguan koneksi saat memuat detail ujian.';
        _isLoading = false;
      });
    }
  }

  void _manageVerifyPolling() {
    if (_proctorVerified) {
      _verifyPollTimer?.cancel();
      _verifyPollTimer = null;
      return;
    }

    // Jika belum terverifikasi, cek otomatis setiap 5 detik tanpa loading layar penuh
    _verifyPollTimer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _isStarting) return;
      _fetchDetail(silent: true);
    });
  }

  bool get _isInProgress {
    final val = _detail['is_in_progress'] ?? false;
    final normalized = val.toString().trim().toLowerCase();
    return val == true || val == 1 || normalized == '1' || normalized == 'true';
  }

  bool get _proctorVerified {
    if (!_detail.containsKey('proctor_verified')) return true;
    final val = _detail['proctor_verified'];
    if (val == null) return true;
    final normalized = val.toString().trim().toLowerCase();
    return val == true ||
        val == 1 ||
        normalized == '1' ||
        normalized == 'true' ||
        normalized == 'y' ||
        normalized == 'yes' ||
        normalized == 'verified';
  }

  bool get _butuhToken {
    if (_isInProgress) return false;
    final val = _detail['wajib_token'] ??
        _detail['pakai_token'] ??
        _detail['butuh_token'] ??
        _detail['token_required'] ??
        false;
    final normalized = val.toString().trim().toLowerCase();
    return val == true || val == 1 || normalized == '1' || normalized == 'true';
  }

  Future<void> _mulaiUjian() async {
    if (_isStarting) return;

    // Jika status di layar masih belum terverifikasi, coba tarik data terbaru dari server dulu
    if (!_proctorVerified) {
      setState(() => _isStarting = true);
      await _fetchDetail(silent: true);
      if (!mounted) return;
      setState(() => _isStarting = false);

      if (!_proctorVerified) {
        _showSnack(
          (_detail['proctor_message'] ??
                  'Menunggu verifikasi kehadiran oleh Pengawas Ruang.')
              .toString(),
          isError: true,
        );
        return;
      }
    }

    if (!_agreedRules) {
      _showSnack(
        'Centang kotak persetujuan tata tertib di atas tombol terlebih dahulu.',
        isError: true,
      );
      return;
    }

    final tokenInput = _tokenController.text.trim().toUpperCase();
    if (_butuhToken && tokenInput.isEmpty) {
      _showSnack('Token ujian wajib diisi sesuai arahan pengawas.',
          isError: true);
      return;
    }

    setState(() => _isStarting = true);
    try {
      final res =
          await ApiService.mulaiUjian(widget.idJadwal, token: tokenInput);
      if (!mounted) return;

      if (res['status'] == true && res['data'] is Map) {
        final examPayload = Map<String, dynamic>.from(res['data'] as Map);

        // Jalankan mode keamanan secara terpisah agar tidak memblokir masuk ruang ujian
        try {
          await ExamSecurity.enableSecureMode();
        } catch (_) {}
        try {
          await ExamSecurity.startLockTask();
        } catch (_) {}

        if (!mounted) return;
        _verifyPollTimer?.cancel();
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => ExamScreen(
              idJadwal: widget.idJadwal,
              initialData: examPayload,
            ),
          ),
        );
      } else {
        _showSnack(
          (res['message'] ??
                  'Tidak dapat memulai ujian. Periksa token atau status verifikasi Anda.')
              .toString(),
          isError: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack('Gagal menghubungi server untuk memulai ujian.',
          isError: true);
    } finally {
      if (mounted) setState(() => _isStarting = false);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor:
            isError ? AppConfig.dangerColor : AppConfig.successColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void dispose() {
    _verifyPollTimer?.cancel();
    _tokenController.dispose();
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
    final mapel =
        (_detail['nama_mapel'] ?? _detail['mapel'] ?? 'Mata Pelajaran')
            .toString();
    final jenis =
        (_detail['jenis_ujian'] ?? _detail['nama_ujian'] ?? 'Ujian CBT')
            .toString();
    final pengawas =
        (_detail['pengawas'] ?? _detail['nama_guru'] ?? '-').toString();
    final ruang = (_detail['ruang'] ?? '-').toString();
    final sesi = (_detail['sesi'] ?? '-').toString();
    final waktuSesi = (_detail['waktu_sesi'] ?? '-').toString();
    final durasi =
        '${_detail['durasi_menit'] ?? _detail['durasi'] ?? _detail['lama_ujian'] ?? 60} Menit';
    final jmlSoal =
        '${_detail['jumlah_soal'] ?? _detail['jml_soal'] ?? '-'} Butir';
    final maxPelanggaran = '${_detail['max_pelanggaran'] ?? 3} Kali';
    final proctorMessage = (_detail['proctor_message'] ?? '').toString();

    final rawRules = _detail['tata_tertib'];
    final List<String> rulesList = rawRules is List
        ? rawRules.map((e) => e.toString()).toList()
        : [
            'Aplikasi akan mengaktifkan mode Pin Layar (Screen Pinning) dan memblokir tangkapan layar.',
            'Dilarang menekan tombol Home, Recent Apps, Split Screen, atau membuka notifikasi melayang.',
            'Setiap upaya keluar aplikasi tercatat otomatis ke server pengawas dan dapat mengunci ujian.',
          ];

    final screen = Scaffold(
      backgroundColor: AppConfig.bgColor,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0.5,
        title: const Text(
          'Konfirmasi Ujian',
          style: TextStyle(
              fontWeight: FontWeight.w800,
              color: AppConfig.textMain,
              fontSize: 17),
        ),
        actions: [
          IconButton(
            tooltip: 'Perbarui Status',
            onPressed: _isLoading ? null : () => _fetchDetail(),
            icon: const Icon(Icons.refresh_rounded, color: AppConfig.textMain),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMsg != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_errorMsg!,
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(color: AppConfig.dangerColor)),
                        const SizedBox(height: 12),
                        ElevatedButton(
                            onPressed: () => _fetchDetail(),
                            child: const Text('Coba Lagi')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    if (!_proctorVerified) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.verified_user_outlined,
                                color: AppConfig.dangerColor, size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                proctorMessage.isNotEmpty
                                    ? proctorMessage
                                    : 'Menunggu verifikasi kehadiran oleh Pengawas Ruang.',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppConfig.dangerColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Kartu Ringkasan Ujian
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppConfig.borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppConfig.primarySoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              jenis,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppConfig.primaryColor),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            mapel,
                            style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: AppConfig.textMain),
                          ),
                          const Divider(height: 24),
                          _infoRow(Icons.meeting_room_outlined, 'Ruang & Sesi',
                              '$ruang • $sesi'),
                          _infoRow(
                              Icons.schedule_rounded, 'Waktu Sesi', waktuSesi),
                          _infoRow(Icons.person_outline_rounded,
                              'Pengawas Ruang', pengawas),
                          _infoRow(
                              Icons.timer_outlined, 'Alokasi Waktu', durasi),
                          _infoRow(Icons.format_list_numbered_rounded,
                              'Jumlah Soal', jmlSoal),
                          _infoRow(Icons.gpp_maybe_outlined,
                              'Batas Pelanggaran', maxPelanggaran),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Kartu Tata Tertib Proctoring
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.shield_outlined,
                                  color: Color(0xFFD97706), size: 20),
                              SizedBox(width: 8),
                              Text(
                                'Tata Tertib Ruang Ujian',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: Color(0xFF92400E)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ...rulesList.asMap().entries.map(
                                (entry) => Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    '${entry.key + 1}. ${entry.value}',
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        height: 1.45,
                                        color: Color(0xFF78350F)),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Input Token Jika Diperlukan
                    if (_butuhToken) ...[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppConfig.borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Token Ujian',
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppConfig.textMain),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _tokenController,
                              textCapitalization: TextCapitalization.characters,
                              magnifierConfiguration:
                                  TextMagnifierConfiguration.disabled,
                              style: const TextStyle(
                                  inherit: true,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2,
                                  fontSize: 16,
                                  color: AppConfig.textMain),
                              decoration: InputDecoration(
                                hintText: 'Masukkan token ujian',
                                hintStyle: const TextStyle(
                                  inherit: true,
                                  fontSize: 14,
                                  letterSpacing: 0,
                                  fontWeight: FontWeight.normal,
                                  color: AppConfig.textMuted,
                                ),
                                prefixIcon:
                                    const Icon(Icons.vpn_key_outlined),
                                filled: true,
                                fillColor: AppConfig.bgColor,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                      color: AppConfig.borderColor),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                      color: AppConfig.borderColor),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _agreedRules
                              ? AppConfig.primaryColor
                              : AppConfig.borderColor,
                        ),
                      ),
                      child: CheckboxListTile(
                        value: _agreedRules,
                        onChanged: (v) =>
                            setState(() => _agreedRules = v ?? false),
                        activeColor: AppConfig.primaryColor,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 2),
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          'Saya siap mengerjakan ujian secara jujur dan menyetujui penguncian layar selama ujian berlangsung.',
                          style: TextStyle(
                              fontSize: 12.5, color: AppConfig.textMain),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: _isStarting ? null : _mulaiUjian,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: !_proctorVerified
                              ? AppConfig.textMuted
                              : (_isInProgress
                                  ? AppConfig.warningColor
                                  : AppConfig.primaryColor),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: _isStarting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 2.5),
                              )
                            : const Icon(Icons.lock_open_rounded),
                        label: Text(
                          _isStarting
                              ? 'Menyiapkan Soal...'
                              : (_isInProgress
                                  ? 'Lanjutkan Kerjakan Ujian'
                                  : 'Mulai Kerjakan Ujian'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
    );

    return _wrapSafeContext(context, screen);
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppConfig.textMuted),
          const SizedBox(width: 10),
          Text(label,
              style:
                  const TextStyle(fontSize: 13, color: AppConfig.textMuted)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppConfig.textMain),
            ),
          ),
        ],
      ),
    );
  }
}
