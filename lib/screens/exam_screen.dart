import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import '../services/exam_security.dart';
import 'dashboard_screen.dart';

class ExamScreen extends StatefulWidget {
  final int idJadwal;
  final Map<String, dynamic> initialData;

  const ExamScreen({
    super.key,
    required this.idJadwal,
    required this.initialData,
  });

  @override
  State<ExamScreen> createState() => _ExamScreenState();
}

class _ExamScreenState extends State<ExamScreen> with WidgetsBindingObserver {
  List<dynamic> _questions = [];
  final Map<String, String> _answers = {};
  final Set<String> _raguSet = {};
  final Set<String> _dirtyQuestionIds = {};

  int _currentIndex = 0;
  int _remainingSeconds = 3600;
  int _violationCount = 0;
  int _maxViolations = 3;

  bool _isSyncing = false;
  bool _isSubmitting = false;
  bool _violationDialogOpen = false;

  Timer? _countdownTimer;
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _parseInitialData();
    _startTimers();
  }

  void _parseInitialData() {
    final rawList = (widget.initialData['soal'] as List<dynamic>?) ??
        (widget.initialData['questions'] as List<dynamic>?) ??
        [];

    _questions = rawList.map((e) => Map<String, dynamic>.from(e as Map)).toList();

    _remainingSeconds = int.tryParse(
          '${widget.initialData['sisa_waktu'] ?? widget.initialData['remaining_seconds'] ?? 3600}',
        ) ??
        3600;
    if (_remainingSeconds <= 0) _remainingSeconds = 60;

    _violationCount = int.tryParse('${widget.initialData['jml_pelanggaran'] ?? 0}') ?? 0;
    _maxViolations = int.tryParse('${widget.initialData['max_pelanggaran'] ?? 3}') ?? 3;

    // Muat jawaban tersimpan sebelumnya jika siswa melanjutkan sesi
    for (final q in _questions) {
      final qId = _extractQuestionId(q);
      final savedAns = (q['jawaban_siswa'] ?? q['jawaban'] ?? '').toString().trim();
      if (savedAns.isNotEmpty) {
        _answers[qId] = savedAns;
      }
      final isRagu = q['ragu'] == 1 || q['ragu'] == true || q['ragu'].toString() == '1';
      if (isRagu) {
        _raguSet.add(qId);
      }
    }
  }

  String _extractQuestionId(Map<String, dynamic> q) {
    return (q['id_soal'] ?? q['id'] ?? '').toString();
  }

  void _startTimers() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_remainingSeconds <= 1) {
        timer.cancel();
        _submitExam(autoSubmit: true);
      } else {
        setState(() => _remainingSeconds--);
      }
    });

    // Kirim perubahan jawaban secara batch setiap 15 detik
    _autoSyncTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _syncAnswersBatch();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _handleSecurityViolation('Keluar dari layar ujian / membuka aplikasi lain');
    } else if (state == AppLifecycleState.resumed) {
      ExamSecurity.enableSecureMode();
      ExamSecurity.startLockTask();
    }
  }

  Future<void> _handleSecurityViolation(String reason) async {
    if (_isSubmitting) return;
    _violationCount++;

    try {
      final res = await ApiService.laporPelanggaran(
        idJadwal: widget.idJadwal,
        jenisPelanggaran: reason,
      );
      if (res['data'] is Map) {
        final srvCount = int.tryParse('${res['data']['jml_pelanggaran'] ?? _violationCount}');
        if (srvCount != null) _violationCount = srvCount;
        if (res['data']['force_submit'] == true) {
          await _submitExam(autoSubmit: true);
          return;
        }
      }
    } catch (_) {}

    if (!mounted) return;
    if (_violationCount >= _maxViolations) {
      await _submitExam(autoSubmit: true);
      return;
    }

    if (!_violationDialogOpen) {
      _violationDialogOpen = true;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AppConfig.dangerColor),
              SizedBox(width: 8),
              Text('Peringatan Pelanggaran!', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ],
          ),
          content: Text(
            'Sistem mendeteksi aktivitas meninggalkan ruang ujian ($reason).\n\n'
            'Pelanggaran tercatat: $_violationCount dari maksimal $_maxViolations kali. '
            'Jika mencapai batas, ujian otomatis dikumpulkan.',
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
          actions: [
            ElevatedButton(
              onPressed: () {
                _violationDialogOpen = false;
                Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(backgroundColor: AppConfig.primaryColor, foregroundColor: Colors.white),
              child: const Text('Kembali Mengerjakan'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _syncAnswersBatch() async {
    if (_dirtyQuestionIds.isEmpty || _isSyncing) return;

    final List<dynamic> batchToSend = [];
    final sentIds = <String>[];

    for (final qId in _dirtyQuestionIds) {
      batchToSend.add({
        'id_soal': qId,
        'jawaban': _answers[qId] ?? '',
        'ragu': _raguSet.contains(qId) ? 1 : 0,
      });
      sentIds.add(qId);
    }

    setState(() => _isSyncing = true);
    try {
      final res = await ApiService.kirimBatchJawaban(
        idJadwal: widget.idJadwal,
        daftarJawaban: batchToSend,
      );
      if (res['status'] == true) {
        _dirtyQuestionIds.removeAll(sentIds);
      }
    } catch (_) {
      // Tetap simpan di _dirtyQuestionIds untuk dicoba ulang pada siklus berikutnya
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  void _selectOption(String qId, String optionKey) {
    setState(() {
      _answers[qId] = optionKey;
      _dirtyQuestionIds.add(qId);
    });
  }

  void _toggleRagu(String qId) {
    setState(() {
      if (_raguSet.contains(qId)) {
        _raguSet.remove(qId);
      } else {
        _raguSet.add(qId);
      }
      _dirtyQuestionIds.add(qId);
    });
  }

  Future<void> _confirmAndSubmit() async {
    final belumDijawab = _questions.length - _answers.length;
    final adaRagu = _raguSet.isNotEmpty;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Selesaikan Ujian?', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        content: Text(
          'Terjawab: ${_answers.length} dari ${_questions.length} soal.\n'
          '${belumDijawab > 0 ? 'Masih ada $belumDijawab soal belum dijawab.\n' : ''}'
          '${adaRagu ? 'Masih ada ${_raguSet.length} soal ditandai ragu-ragu.\n' : ''}\n'
          'Setelah dikumpulkan, jawaban tidak dapat diubah lagi.',
          style: const TextStyle(fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Periksa Lagi')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppConfig.successColor, foregroundColor: Colors.white),
            child: const Text('Ya, Kumpulkan'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await _submitExam(autoSubmit: false);
    }
  }

  Future<void> _submitExam({required bool autoSubmit}) async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    _countdownTimer?.cancel();
    _autoSyncTimer?.cancel();

    // Pastikan sisa jawaban terkirim dulu sebelum submit final
    await _syncAnswersBatch();

    try {
      await ApiService.submitUjian(idJadwal: widget.idJadwal);
    } catch (_) {}

    // Lepaskan penguncian layar Android
    await ExamSecurity.stopLockTask();
    await ExamSecurity.disableSecureMode();

    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const DashboardScreen()),
      (_) => false,
    );
  }

  String _formatTimer(int totalSec) {
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    final hh = h.toString().padLeft(2, '0');
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$hh:$mm:$ss' : '$mm:$ss';
  }

  void _openQuestionGrid() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Navigasi Nomor Soal', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
                child: GridView.builder(
                  shrinkWrap: true,
                  itemCount: _questions.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 5,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  itemBuilder: (_, idx) {
                    final qId = _extractQuestionId(_questions[idx]);
                    final isCurrent = idx == _currentIndex;
                    final isRagu = _raguSet.contains(qId);
                    final isAnswered = _answers.containsKey(qId);

                    Color bg = Colors.white;
                    Color fg = AppConfig.textMain;
                    if (isRagu) {
                      bg = AppConfig.warningColor;
                      fg = Colors.white;
                    } else if (isAnswered) {
                      bg = AppConfig.primaryColor;
                      fg = Colors.white;
                    }

                    return InkWell(
                      onTap: () {
                        setState(() => _currentIndex = idx);
                        Navigator.pop(ctx);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCurrent ? AppConfig.textMain : AppConfig.borderColor,
                            width: isCurrent ? 2.2 : 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${idx + 1}',
                          style: TextStyle(fontWeight: FontWeight.w800, color: fg),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_questions.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Ruang Ujian')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Daftar soal kosong pada jadwal ini.'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => _submitExam(autoSubmit: false),
                child: const Text('Kembali ke Dashboard'),
              ),
            ],
          ),
        ),
      );
    }

    final currentQ = _questions[_currentIndex];
    final qId = _extractQuestionId(currentQ);
    final soalHtml = (currentQ['soal'] ?? currentQ['pertanyaan'] ?? '').toString();
    final selectedOpt = _answers[qId] ?? '';
    final isRagu = _raguSet.contains(qId);

    final options = [
      if ((currentQ['opsi_a'] ?? '').toString().isNotEmpty) {'key': 'A', 'html': currentQ['opsi_a'].toString()},
      if ((currentQ['opsi_b'] ?? '').toString().isNotEmpty) {'key': 'B', 'html': currentQ['opsi_b'].toString()},
      if ((currentQ['opsi_c'] ?? '').toString().isNotEmpty) {'key': 'C', 'html': currentQ['opsi_c'].toString()},
      if ((currentQ['opsi_d'] ?? '').toString().isNotEmpty) {'key': 'D', 'html': currentQ['opsi_d'].toString()},
      if ((currentQ['opsi_e'] ?? '').toString().isNotEmpty) {'key': 'E', 'html': currentQ['opsi_e'].toString()},
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Tombol kembali dinonaktifkan selama ujian berlangsung.'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          automaticallyImplyLeading: false,
          elevation: 1,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppConfig.primarySoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Soal ${_currentIndex + 1}/${_questions.length}',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppConfig.primaryColor),
                ),
              ),
              const SizedBox(width: 8),
              if (_isSyncing)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _remainingSeconds < 300 ? AppConfig.dangerColor : AppConfig.textMain,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.timer_outlined, color: Colors.white, size: 15),
                    const SizedBox(width: 5),
                    Text(
                      _formatTimer(_remainingSeconds),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Daftar Nomor Soal',
              onPressed: _openQuestionGrid,
              icon: const Icon(Icons.grid_view_rounded, color: AppConfig.textMain),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            // Kotak Pertanyaan
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppConfig.borderColor),
              ),
              child: HtmlWidget(
                soalHtml,
                textStyle: const TextStyle(fontSize: 15, height: 1.55, color: AppConfig.textMain),
              ),
            ),
            const SizedBox(height: 16),

            // Daftar Pilihan Jawaban
            ...options.map((opt) {
              final key = opt['key']!;
              final isSelected = selectedOpt == key;
              return GestureDetector(
                onTap: () => _selectOption(qId, key),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isSelected ? AppConfig.primarySoft : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected ? AppConfig.primaryColor : AppConfig.borderColor,
                      width: isSelected ? 1.8 : 1,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: isSelected ? AppConfig.primaryColor : AppConfig.bgColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected ? AppConfig.primaryColor : AppConfig.borderColor,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          key,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: isSelected ? Colors.white : AppConfig.textMain,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: HtmlWidget(
                            opt['html']!,
                            textStyle: const TextStyle(fontSize: 14.5, color: AppConfig.textMain),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: AppConfig.borderColor)),
            ),
            child: Row(
              children: [
                OutlinedButton(
                  onPressed: _currentIndex > 0 ? () => setState(() => _currentIndex--) : null,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Icon(Icons.chevron_left_rounded),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _toggleRagu(qId),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: isRagu ? AppConfig.warningColor : Colors.white,
                      foregroundColor: isRagu ? Colors.white : AppConfig.warningColor,
                      side: const BorderSide(color: AppConfig.warningColor),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.flag_rounded, size: 18),
                    label: const Text('Ragu', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 8),
                if (_currentIndex < _questions.length - 1)
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => setState(() => _currentIndex++),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConfig.primaryColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      label: const Text('Lanjut', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  )
                else
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isSubmitting ? null : _confirmAndSubmit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConfig.successColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                      label: const Text('Selesai', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}