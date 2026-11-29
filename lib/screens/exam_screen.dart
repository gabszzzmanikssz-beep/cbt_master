import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';
import '../services/exam_security.dart';
import 'dashboard_screen.dart';

typedef JsonMap = Map<String, dynamic>;
typedef OptionMap = Map<String, String>;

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
  List<JsonMap> _questions = [];
  final Map<String, String> _answers = {};
  final Set<String> _raguSet = {};
  final Set<String> _dirtyQuestionIds = {};
  final TextEditingController _essayController = TextEditingController();

  int _currentIndex = 0;
  int _remainingSeconds = 3600;
  int _violationCount = 0;
  int _maxViolations = 3;
  String _mapelTitle = 'Ruang Ujian';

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
    _syncEssayControllerForCurrent();
    _startTimers();
  }

  void _parseInitialData() {
    final rawList = (widget.initialData['questions'] as List<dynamic>?) ??
        (widget.initialData['soal'] as List<dynamic>?) ??
        [];

    _questions = rawList
        .whereType()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    _mapelTitle =
        (widget.initialData['nama_mapel'] ?? 'Ruang Ujian').toString();

    _remainingSeconds = int.tryParse(
          '${widget.initialData['remaining_seconds'] ?? widget.initialData['sisa_waktu'] ?? 3600}',
        ) ??
        3600;
    if (_remainingSeconds <= 0) _remainingSeconds = 60;

    _violationCount =
        int.tryParse('${widget.initialData['jml_pelanggaran'] ?? 0}') ?? 0;
    _maxViolations =
        int.tryParse('${widget.initialData['max_pelanggaran'] ?? 3}') ?? 3;

    // Muat jawaban & status ragu tersimpan sebelumnya dari Api.php
    for (final q in _questions) {
      final qId = _extractQuestionId(q);
      final savedAns = (q['saved_answer'] ??
              q['jawaban_siswa'] ??
              q['jawaban'] ??
              '')
          .toString()
          .trim();
      if (savedAns.isNotEmpty &&
          savedAns != '[]' &&
          savedAns != '{}' &&
          savedAns != 'a:0:{}') {
        _answers[qId] = savedAns;
      }
      final rawRagu = q['is_ragu'] ?? q['ragu'] ?? false;
      final isRagu =
          rawRagu == true || rawRagu == 1 || rawRagu.toString() == '1';
      if (isRagu) {
        _raguSet.add(qId);
      }
    }
  }

  String _extractQuestionId(Map<String, dynamic> q) {
    return (q['id_soal'] ?? q['id'] ?? '').toString();
  }

  String _sanitizeHtml(String raw) {
    if (raw.trim().isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'\bsrc\s*=\s*""', caseSensitive: false), '')
        .replaceAll(RegExp(r"\bsrc\s*=\s*''", caseSensitive: false), '');
  }

  bool _isQuestionAnswered(String qId) {
    final val = (_answers[qId] ?? '').trim();
    if (val.isEmpty || val == '[]' || val == '{}' || val == 'a:0:{}') {
      return false;
    }
    return true;
  }

  int _countAnsweredQuestions() {
    int count = 0;
    for (final q in _questions) {
      final qId = _extractQuestionId(q);
      if (_isQuestionAnswered(qId)) {
        count++;
      }
    }
    return count;
  }

  void _syncEssayControllerForCurrent() {
    if (_questions.isEmpty) return;
    final safeIndex = _currentIndex.clamp(0, _questions.length - 1);
    final qId = _extractQuestionId(_questions[safeIndex]);
    _essayController.text = _answers[qId] ?? '';
  }

  void _goToQuestion(int index) {
    if (index < 0 || index >= _questions.length) return;
    setState(() {
      _currentIndex = index;
    });
    _syncEssayControllerForCurrent();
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
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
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
      ).timeout(const Duration(seconds: 8));
      if (res['data'] is Map) {
        final srvCount =
            int.tryParse('${res['data']['jml_pelanggaran'] ?? _violationCount}');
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
        builder: (ctx) => _wrapSafeContext(
          ctx,
          AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: AppConfig.dangerColor),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Peringatan Pelanggaran!',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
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
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConfig.primaryColor,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Kembali Mengerjakan'),
              ),
            ],
          ),
        ),
      );
    }
  }

  Future<void> _syncAnswersBatch({bool forceAll = false}) async {
    if (_isSyncing && !forceAll) return;

    final List<JsonMap> batchToSend = [];
    final sentIds = <String>[];

    if (forceAll) {
      for (final q in _questions) {
        final qId = _extractQuestionId(q);
        if (qId.isEmpty) continue;
        final ans = _answers[qId] ?? '';
        final isRagu = _raguSet.contains(qId);
        if (ans.isNotEmpty || isRagu || _dirtyQuestionIds.contains(qId)) {
          batchToSend.add({
            'id_soal': int.tryParse(qId) ?? qId,
            'jawaban': ans,
            'ragu': isRagu ? 1 : 0,
          });
          sentIds.add(qId);
        }
      }
    } else {
      if (_dirtyQuestionIds.isEmpty) return;
      for (final qId in _dirtyQuestionIds) {
        batchToSend.add({
          'id_soal': int.tryParse(qId) ?? qId,
          'jawaban': _answers[qId] ?? '',
          'ragu': _raguSet.contains(qId) ? 1 : 0,
        });
        sentIds.add(qId);
      }
    }

    if (batchToSend.isEmpty) return;

    if (mounted) setState(() => _isSyncing = true);
    try {
      final res = await ApiService.kirimBatchJawaban(
        idJadwal: widget.idJadwal,
        daftarJawaban: batchToSend,
      ).timeout(const Duration(seconds: 12));

      if (res['status'] == true) {
        _dirtyQuestionIds.removeAll(sentIds);
        if (res['data'] is Map && !forceAll) {
          final data = Map<String, dynamic>.from(res['data'] as Map);
          if (data['force_finish'] == true) {
            await _submitExam(autoSubmit: true);
            return;
          }
          final srvRemaining =
              int.tryParse('${data['remaining_seconds'] ?? -1}') ?? -1;
          if (srvRemaining > 0 &&
              (srvRemaining - _remainingSeconds).abs() > 5 &&
              mounted) {
            setState(() => _remainingSeconds = srvRemaining);
          }
        }
      }
    } catch (_) {
      // Tetap simpan di _dirtyQuestionIds untuk dicoba ulang pada siklus berikutnya
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  void _selectSingleOption(String qId, String optionKey) {
    setState(() {
      _answers[qId] = optionKey;
      _dirtyQuestionIds.add(qId);
    });
  }

  void _toggleMultiOption(String qId, String optionKey) {
    List<String> currentSelected = [];
    final existing = _answers[qId] ?? '';
    if (existing.isNotEmpty) {
      try {
        final decoded = jsonDecode(existing);
        if (decoded is List) {
          currentSelected = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {
        currentSelected = existing
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }

    if (currentSelected.contains(optionKey)) {
      currentSelected.remove(optionKey);
    } else {
      currentSelected.add(optionKey);
    }

    setState(() {
      if (currentSelected.isEmpty) {
        _answers.remove(qId);
      } else {
        _answers[qId] = jsonEncode(currentSelected);
      }
      _dirtyQuestionIds.add(qId);
    });
  }

  Map<String, String> _parseMatchingAnswerMap(String rawSaved) {
    final Map<String, String> result = {};
    if (rawSaved.trim().isEmpty) return result;
    try {
      final decoded = jsonDecode(rawSaved);
      if (decoded is Map) {
        decoded.forEach((k, v) {
          if (v is List && v.isNotEmpty) {
            result[k.toString()] = v.first.toString();
          } else if (v != null && v.toString().trim().isNotEmpty) {
            result[k.toString()] = v.toString().trim();
          }
        });
      }
    } catch (_) {}
    return result;
  }

  void _selectMatchingPair(String qId, String leftKey, String rightKey) {
    final currentPairs = _parseMatchingAnswerMap(_answers[qId] ?? '');
    if (currentPairs[leftKey] == rightKey) {
      currentPairs.remove(leftKey);
    } else {
      currentPairs[leftKey] = rightKey;
    }

    setState(() {
      if (currentPairs.isEmpty) {
        _answers.remove(qId);
      } else {
        _answers[qId] = jsonEncode(currentPairs);
      }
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
    if (_isSubmitting) return;

    final answeredCount = _countAnsweredQuestions();
    final belumDijawab = _questions.length - answeredCount;
    final adaRagu = _raguSet.isNotEmpty;

    bool? ok;
    try {
      ok = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => _wrapSafeContext(
          ctx,
          AlertDialog(
            title: const Text(
              'Selesaikan Ujian?',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
            content: Text(
              'Terjawab: $answeredCount dari ${_questions.length} soal.\n'
              '${belumDijawab > 0 ? 'Belum dijawab: $belumDijawab soal.\n' : ''}'
              '${adaRagu ? 'Ditandai ragu-ragu: ${_raguSet.length} soal.\n' : ''}\n'
              'Setelah dikumpulkan, jawaban tidak dapat diubah lagi.',
              style: const TextStyle(fontSize: 13.5, height: 1.45),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Periksa Lagi'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConfig.successColor,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Ya, Kumpulkan'),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      // Fallback jika dialog gagal dirender pada konteks perangkat tertentu
      ok = true;
    }

    if (ok == true) {
      await _submitExam(autoSubmit: false);
    }
  }

  Future<void> _submitExam({required bool autoSubmit}) async {
    if (_isSubmitting) return;
    if (mounted) setState(() => _isSubmitting = true);

    _countdownTimer?.cancel();
    _autoSyncTimer?.cancel();

    // Kirim seluruh jawaban ke server sebelum mengakhiri sesi agar terbaca di Admin
    await _syncAnswersBatch(forceAll: true);

    Map<String, dynamic>? summaryData;
    try {
      final res = await ApiService.submitUjian(idJadwal: widget.idJadwal)
          .timeout(const Duration(seconds: 12));
      if (res['data'] is Map) {
        summaryData = Map<String, dynamic>.from(res['data'] as Map);
      }
    } catch (_) {}

    // Lepaskan penguncian layar Android dengan timeout agar tidak pernah tertahan
    try {
      await ExamSecurity.stopLockTask().timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      await ExamSecurity.disableSecureMode().timeout(const Duration(seconds: 3));
    } catch (_) {}

    if (!mounted) return;

    if (summaryData != null && summaryData['tampil_nilai'] == true) {
      try {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => _wrapSafeContext(
            ctx,
            AlertDialog(
              title: const Text(
                'Ujian Selesai',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              content: Text(
                'Terjawab: ${summaryData!['terjawab'] ?? '-'} / ${summaryData['total_soal'] ?? '-'}\n'
                'Benar PG: ${summaryData['pg_benar'] ?? '-'}\n'
                'Skor Sementara: ${summaryData['skor_sementara'] ?? '-'}',
                style: const TextStyle(fontSize: 14, height: 1.5),
              ),
              actions: [
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConfig.primaryColor,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Ke Dashboard'),
                ),
              ],
            ),
          ),
        );
      } catch (_) {}
    }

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
    final totalSoal = _questions.length;
    final terjawabCount = _countAnsweredQuestions();
    final raguCount = _raguSet.length;
    final belumCount = (totalSoal - terjawabCount).clamp(0, totalSoal);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return _wrapSafeContext(
          ctx,
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: AppConfig.borderColor,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Detail Soal • $_mapelTitle',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConfig.textMain,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppConfig.primarySoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Total: $totalSoal Soal',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: AppConfig.primaryColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Ringkasan status jumlah soal
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppConfig.bgColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppConfig.borderColor),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildLegendBadge(
                          color: AppConfig.primaryColor,
                          label: 'Dijawab',
                          count: terjawabCount,
                        ),
                        _buildLegendBadge(
                          color: AppConfig.warningColor,
                          label: 'Ragu',
                          count: raguCount,
                        ),
                        _buildLegendBadge(
                          color: Colors.white,
                          borderColor: AppConfig.borderColor,
                          label: 'Kosong',
                          count: belumCount,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.45,
                    ),
                    child: GridView.builder(
                      shrinkWrap: true,
                      itemCount: _questions.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 5,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                      ),
                      itemBuilder: (_, idx) {
                        final qId = _extractQuestionId(_questions[idx]);
                        final isCurrent = idx == _currentIndex;
                        final isRagu = _raguSet.contains(qId);
                        final isAnswered = _isQuestionAnswered(qId);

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
                            Navigator.pop(ctx);
                            _goToQuestion(idx);
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            decoration: BoxDecoration(
                              color: bg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isCurrent
                                    ? AppConfig.textMain
                                    : AppConfig.borderColor,
                                width: isCurrent ? 2.2 : 1,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${idx + 1}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: fg,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLegendBadge({
    required Color color,
    Color? borderColor,
    required String label,
    required int count,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: borderColor ?? color),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$label: $count',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppConfig.textMain,
          ),
        ),
      ],
    );
  }

  List<OptionMap> _extractNormalizedOptions(Map<String, dynamic> currentQ) {
    final rawOpts = currentQ['options'];
    if (rawOpts is List && rawOpts.isNotEmpty) {
      return rawOpts.whereType().map((item) {
        final m = Map<String, dynamic>.from(item);
        final key = (m['key'] ?? m['label'] ?? '').toString();
        final label = (m['label'] ?? key).toString();
        final html =
            _sanitizeHtml((m['text_html'] ?? m['html'] ?? '').toString());
        return {'key': key, 'label': label, 'html': html};
      }).toList();
    }

    // Fallback apabila format lama opsi_a..opsi_e dikirim
    return [
      if ((currentQ['opsi_a'] ?? '').toString().isNotEmpty)
        {
          'key': 'A',
          'label': 'A',
          'html': _sanitizeHtml(currentQ['opsi_a'].toString())
        },
      if ((currentQ['opsi_b'] ?? '').toString().isNotEmpty)
        {
          'key': 'B',
          'label': 'B',
          'html': _sanitizeHtml(currentQ['opsi_b'].toString())
        },
      if ((currentQ['opsi_c'] ?? '').toString().isNotEmpty)
        {
          'key': 'C',
          'label': 'C',
          'html': _sanitizeHtml(currentQ['opsi_c'].toString())
        },
      if ((currentQ['opsi_d'] ?? '').toString().isNotEmpty)
        {
          'key': 'D',
          'label': 'D',
          'html': _sanitizeHtml(currentQ['opsi_d'].toString())
        },
      if ((currentQ['opsi_e'] ?? '').toString().isNotEmpty)
        {
          'key': 'E',
          'label': 'E',
          'html': _sanitizeHtml(currentQ['opsi_e'].toString())
        },
    ];
  }

  List> _extractMatchingLeftItems(
      Map<String, dynamic> currentQ) {
    final rawLeft = currentQ['matching_left'];
    if (rawLeft is List && rawLeft.isNotEmpty) {
      int idx = 1;
      return rawLeft.whereType().map((item) {
        final m = Map<String, dynamic>.from(item);
        final key = (m['key'] ?? '$idx').toString();
        final no = (m['no'] ?? '$idx').toString();
        final html =
            _sanitizeHtml((m['text_html'] ?? m['html'] ?? '').toString());
        idx++;
        return {'key': key, 'no': no, 'html': html};
      }).toList();
    }
    return [];
  }

  List> _extractMatchingRightItems(
      Map<String, dynamic> currentQ) {
    final rawRight = currentQ['matching_right'] ?? currentQ['options'];
    if (rawRight is List && rawRight.isNotEmpty) {
      int idx = 0;
      return rawRight.whereType().map((item) {
        final m = Map<String, dynamic>.from(item);
        final fallbackLabel = String.fromCharCode(65 + idx);
        final key = (m['key'] ?? '${idx + 1}').toString();
        final label = (m['label'] ?? fallbackLabel).toString();
        final html =
            _sanitizeHtml((m['text_html'] ?? m['html'] ?? '').toString());
        idx++;
        return {'key': key, 'label': label, 'html': html};
      }).toList();
    }
    return [];
  }

  Widget _buildMatchingQuestionSection(
      String qId, Map<String, dynamic> currentQ) {
    final leftItems = _extractMatchingLeftItems(currentQ);
    final rightItems = _extractMatchingRightItems(currentQ);
    final selectedPairs = _parseMatchingAnswerMap(_answers[qId] ?? '');

    if (leftItems.isEmpty || rightItems.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppConfig.borderColor),
        ),
        child: const Text(
          'Pasangan soal menjodohkan belum tersedia pada Bank Soal ini.',
          style: TextStyle(fontSize: 14, color: AppConfig.textMuted),
        ),
      );
    }

    final Map<String, Map<String, String>> rightByKey = {
      for (final r in rightItems) r['key']!: r,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Daftar Pilihan Pasangan (Kolom Kanan)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppConfig.borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pilihan Pasangan Jawaban:',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppConfig.primaryColor,
                ),
              ),
              const SizedBox(height: 10),
              ...rightItems.map((r) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: AppConfig.primarySoft,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          r['label']!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: AppConfig.primaryColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: HtmlWidget(
                            r['html']!,
                            textStyle: const TextStyle(
                              fontSize: 14,
                              color: AppConfig.textMain,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 14),

        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            'Cocokkan Pernyataan Berikut dengan Pilihan di Atas:',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: AppConfig.textMain,
            ),
          ),
        ),

        // Daftar Pernyataan (Kolom Kiri) + Tombol Pilihan Pasangan
        ...leftItems.map((left) {
          final leftKey = left['key']!;
          final chosenRightKey = selectedPairs[leftKey];
          final chosenRightObj =
              chosenRightKey != null ? rightByKey[chosenRightKey] : null;

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: chosenRightObj != null
                  ? AppConfig.primarySoft.withValues(alpha: 0.45)
                  : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: chosenRightObj != null
                    ? AppConfig.primaryColor
                    : AppConfig.borderColor,
                width: chosenRightObj != null ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppConfig.textMain,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${left['no']}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HtmlWidget(
                        left['html']!,
                        textStyle: const TextStyle(
                          fontSize: 14.5,
                          color: AppConfig.textMain,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: rightItems.map((r) {
                    final rKey = r['key']!;
                    final isPicked = chosenRightKey == rKey;
                    return InkWell(
                      onTap: () => _selectMatchingPair(qId, leftKey, rKey),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: isPicked
                              ? AppConfig.primaryColor
                              : AppConfig.bgColor,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isPicked
                                ? AppConfig.primaryColor
                                : AppConfig.borderColor,
                          ),
                        ),
                        child: Text(
                          'Pasangan ${r['label']}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color:
                                isPicked ? Colors.white : AppConfig.textMain,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  String _getJenisSoalLabel(int jenisSoal) {
    switch (jenisSoal) {
      case 1:
        return 'Pilihan Ganda';
      case 2:
        return 'PG Kompleks (Pilih > 1)';
      case 3:
        return 'Menjodohkan';
      case 4:
        return 'Isian Singkat';
      case 5:
        return 'Uraian / Essai';
      default:
        return 'Soal Ujian';
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _autoSyncTimer?.cancel();
    _essayController.dispose();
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
    if (_questions.isEmpty) {
      return _wrapSafeContext(
        context,
        Scaffold(
          appBar: AppBar(title: Text(_mapelTitle)),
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
        ),
      );
    }

    final safeIndex = _currentIndex.clamp(0, _questions.length - 1);
    final currentQ = _questions[safeIndex];
    final qId = _extractQuestionId(currentQ);
    final int jenisSoal = int.tryParse('${currentQ['jenis'] ?? 1}') ?? 1;
    final soalHtml = _sanitizeHtml((currentQ['question_html'] ??
            currentQ['soal'] ??
            currentQ['pertanyaan'] ??
            '')
        .toString());
    final selectedOpt = _answers[qId] ?? '';
    final isRagu = _raguSet.contains(qId);
    final options = _extractNormalizedOptions(currentQ);
    final answeredCount = _countAnsweredQuestions();

    List<String> multiSelectedKeys = [];
    if (jenisSoal == 2 && selectedOpt.isNotEmpty) {
      try {
        final decoded = jsonDecode(selectedOpt);
        if (decoded is List) {
          multiSelectedKeys = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }

    final screen = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content:
                  Text('Tombol kembali dinonaktifkan selama ujian berlangsung.'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
      child: Scaffold(
        backgroundColor: AppConfig.bgColor,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          automaticallyImplyLeading: false,
          elevation: 1,
          titleSpacing: 12,
          title: Row(
            children: [
              InkWell(
                onTap: _openQuestionGrid,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppConfig.primarySoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Soal ${safeIndex + 1}/${_questions.length}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppConfig.primaryColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.grid_view_rounded,
                        size: 15,
                        color: AppConfig.primaryColor,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (_isSyncing)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: _remainingSeconds < 300
                      ? AppConfig.dangerColor
                      : AppConfig.textMain,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.timer_outlined,
                        color: Colors.white, size: 14),
                    const SizedBox(width: 4),
                    Text(
                      _formatTimer(_remainingSeconds),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: TextButton.icon(
                onPressed: _openQuestionGrid,
                style: TextButton.styleFrom(
                  foregroundColor: AppConfig.textMain,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.list_alt_rounded, size: 19),
                label: Text(
                  '$answeredCount/${_questions.length}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            // Badge Jenis Soal
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppConfig.borderColor),
                    ),
                    child: Text(
                      _getJenisSoalLabel(jenisSoal),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConfig.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),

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
                textStyle: const TextStyle(
                  fontSize: 15,
                  height: 1.55,
                  color: AppConfig.textMain,
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Render berdasarkan Jenis Soal:
            // 3 = Menjodohkan | 1 & 2 = PG / PG Kompleks | 4 & 5 = Isian / Essai
            if (jenisSoal == 3)
              _buildMatchingQuestionSection(qId, currentQ)
            else if ((jenisSoal == 1 || jenisSoal == 2) && options.isNotEmpty)
              ...options.map((opt) {
                final key = opt['key']!;
                final label = opt['label']!;
                final isSelected = jenisSoal == 2
                    ? multiSelectedKeys.contains(key)
                    : selectedOpt == key;

                return GestureDetector(
                  onTap: () => jenisSoal == 2
                      ? _toggleMultiOption(qId, key)
                      : _selectSingleOption(qId, key),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isSelected ? AppConfig.primarySoft : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected
                            ? AppConfig.primaryColor
                            : AppConfig.borderColor,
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
                            color: isSelected
                                ? AppConfig.primaryColor
                                : AppConfig.bgColor,
                            shape: jenisSoal == 2
                                ? BoxShape.rectangle
                                : BoxShape.circle,
                            borderRadius: jenisSoal == 2
                                ? BorderRadius.circular(8)
                                : null,
                            border: Border.all(
                              color: isSelected
                                  ? AppConfig.primaryColor
                                  : AppConfig.borderColor,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            label,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: isSelected
                                  ? Colors.white
                                  : AppConfig.textMain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: HtmlWidget(
                              opt['html']!,
                              textStyle: const TextStyle(
                                fontSize: 14.5,
                                color: AppConfig.textMain,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              })
            else
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppConfig.borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      jenisSoal == 4
                          ? 'Jawaban Isian Singkat:'
                          : 'Jawaban Uraian / Essai:',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppConfig.textMain,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _essayController,
                      maxLines: jenisSoal == 5 ? 5 : 2,
                      magnifierConfiguration:
                          TextMagnifierConfiguration.disabled,
                      style: const TextStyle(
                        inherit: true,
                        fontSize: 14.5,
                        color: AppConfig.textMain,
                      ),
                      onChanged: (val) {
                        if (val.trim().isEmpty) {
                          _answers.remove(qId);
                        } else {
                          _answers[qId] = val;
                        }
                        _dirtyQuestionIds.add(qId);
                      },
                      decoration: InputDecoration(
                        hintText: 'Ketik jawaban Anda di sini...',
                        hintStyle: const TextStyle(
                          inherit: true,
                          fontSize: 14,
                          color: AppConfig.textMuted,
                        ),
                        filled: true,
                        fillColor: AppConfig.bgColor,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppConfig.borderColor),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppConfig.borderColor),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
                  onPressed: safeIndex > 0
                      ? () => _goToQuestion(safeIndex - 1)
                      : null,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Icon(Icons.chevron_left_rounded),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _toggleRagu(qId),
                    style: OutlinedButton.styleFrom(
                      backgroundColor:
                          isRagu ? AppConfig.warningColor : Colors.white,
                      foregroundColor:
                          isRagu ? Colors.white : AppConfig.warningColor,
                      side: const BorderSide(color: AppConfig.warningColor),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.flag_rounded, size: 18),
                    label: const Text(
                      'Ragu',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (safeIndex < _questions.length - 1)
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _goToQuestion(safeIndex + 1),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConfig.primaryColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      label: const Text(
                        'Lanjut',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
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
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_circle_outline_rounded,
                              size: 18),
                      label: Text(
                        _isSubmitting ? 'Mengirim...' : 'Selesai',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return _wrapSafeContext(context, screen);
  }
}
