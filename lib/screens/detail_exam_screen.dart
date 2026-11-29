import 'package:material_ui/material_ui.dart';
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

  @override
  void initState() {
    super.initState();
    _fetchDetail();
  }

  Future<void> _fetchDetail() async {
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });

    try {
      final res = await ApiService.getDetailUjian(widget.idJadwal);
      if (!mounted) return;

      if (res['status'] == true && res['data'] != null) {
        setState(() {
          _detail = res['data'] as Map<String, dynamic>;
          _isLoading = false;
        });
      } else {
        setState(() {
          _errorMsg = (res['message'] ?? 'Gagal memuat detail ujian.').toString();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'Terjadi gangguan koneksi saat memuat detail ujian.';
        _isLoading = false;
      });
    }
  }

  bool get _butuhToken {
    final val = _detail['pakai_token'] ?? _detail['butuh_token'] ?? _detail['token_required'] ?? 0;
    return val == true || val == 1 || val.toString() == '1';
  }

  Future<void> _mulaiUjian() async {
    if (!_agreedRules) {
      _showSnack('Centang pernyataan persetujuan tata tertib terlebih dahulu.', isError: true);
      return;
    }

    final tokenInput = _tokenController.text.trim().toUpperCase();
    if (_butuhToken && tokenInput.isEmpty) {
      _showSnack('Token ujian wajib diisi sesuai arahan pengawas.', isError: true);
      return;
    }

    setState(() => _isStarting = true);
    try {
      final res = await ApiService.mulaiUjian(widget.idJadwal, token: tokenInput);
      if (!mounted) return;

      if (res['status'] == true && res['data'] != null) {
        final examPayload = res['data'] as Map<String, dynamic>;

        // Aktifkan pengamanan layar & Screen Pinning sebelum masuk ruang soal
        await ExamSecurity.enableSecureMode();
        await ExamSecurity.startLockTask();

        if (!mounted) return;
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
        _showSnack((res['message'] ?? 'Tidak dapat memulai ujian. Periksa token Anda.').toString(), isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack('Gagal menghubungi server untuk memulai ujian.', isError: true);
    } finally {
      if (mounted) setState(() => _isStarting = false);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppConfig.dangerColor : AppConfig.successColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mapel = (_detail['nama_mapel'] ?? _detail['mapel'] ?? 'Mata Pelajaran').toString();
    final jenis = (_detail['nama_ujian'] ?? _detail['jenis_ujian'] ?? 'Ujian CBT').toString();
    final guru = (_detail['nama_guru'] ?? _detail['guru'] ?? '-').toString();
    final durasi = '${_detail['durasi'] ?? _detail['lama_ujian'] ?? 60} Menit';
    final jmlSoal = '${_detail['jumlah_soal'] ?? _detail['jml_soal'] ?? '-'} Butir';
    final maxPelanggaran = '${_detail['max_pelanggaran'] ?? 3} Kali';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Konfirmasi Ujian',
          style: TextStyle(fontWeight: FontWeight.w800, color: AppConfig.textMain, fontSize: 17),
        ),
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
                        Text(_errorMsg!, textAlign: TextAlign.center, style: const TextStyle(color: AppConfig.dangerColor)),
                        const SizedBox(height: 12),
                        ElevatedButton(onPressed: _fetchDetail, child: const Text('Coba Lagi')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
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
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppConfig.primarySoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              jenis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppConfig.primaryColor),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            mapel,
                            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppConfig.textMain),
                          ),
                          const Divider(height: 24),
                          _infoRow(Icons.person_outline_rounded, 'Guru Pengampu', guru),
                          _infoRow(Icons.timer_outlined, 'Alokasi Waktu', durasi),
                          _infoRow(Icons.format_list_numbered_rounded, 'Jumlah Soal', jmlSoal),
                          _infoRow(Icons.gpp_maybe_outlined, 'Batas Pelanggaran', maxPelanggaran),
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
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.shield_outlined, color: Color(0xFFD97706), size: 20),
                              SizedBox(width: 8),
                              Text(
                                'Tata Tertib Ruang Ujian',
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: Color(0xFF92400E)),
                              ),
                            ],
                          ),
                          SizedBox(height: 10),
                          Text(
                            '1. Aplikasi akan mengaktifkan mode Pin Layar (Screen Pinning) dan memblokir tangkapan layar.\n'
                            '2. Dilarang menekan tombol Home, Recent Apps, Split Screen, atau membuka notifikasi melayang.\n'
                            '3. Setiap upaya keluar aplikasi tercatat otomatis ke server pengawas dan dapat mengunci ujian.',
                            style: TextStyle(fontSize: 12.5, height: 1.5, color: Color(0xFF78350F)),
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
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppConfig.textMain),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _tokenController,
                              textCapitalization: TextCapitalization.characters,
                              style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2, fontSize: 16),
                              decoration: InputDecoration(
                                hintText: 'Masukkan 6 digit token',
                                prefixIcon: const Icon(Icons.vpn_key_outlined),
                                filled: true,
                                fillColor: AppConfig.bgColor,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: AppConfig.borderColor),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    CheckboxListTile(
                      value: _agreedRules,
                      onChanged: (v) => setState(() => _agreedRules = v ?? false),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text(
                        'Saya siap mengerjakan ujian secara jujur dan menyetujui penguncian layar selama ujian berlangsung.',
                        style: TextStyle(fontSize: 12.5, color: AppConfig.textMain),
                      ),
                    ),
                    const SizedBox(height: 14),

                    SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: _isStarting ? null : _mulaiUjian,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConfig.primaryColor,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: _isStarting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                              )
                            : const Icon(Icons.lock_open_rounded),
                        label: Text(
                          _isStarting ? 'Menyiapkan Soal...' : 'Mulai Kerjakan Ujian',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppConfig.textMuted),
          const SizedBox(width: 10),
          Text(label, style: const TextStyle(fontSize: 13, color: AppConfig.textMuted)),
          const Spacer(),
          Text(value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppConfig.textMain)),
        ],
      ),
    );
  }
}