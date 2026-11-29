<?php
defined('BASEPATH') OR exit('No direct script access allowed');

#[\AllowDynamicProperties]
class Api extends CI_Controller
{
    // Konfigurasi Versi APK Flutter
    private $minApkVersionCode = 1;
    private $latestApkVersion  = '1.0.0';
    private $apkDownloadUrl    = '';
    private $tokenTtlHours     = 12;

    public function __construct()
    {
        parent::__construct();
        date_default_timezone_set('Asia/Jakarta');
        @ini_set('display_errors', '0');
        error_reporting(0);

        $this->load->database();
        $this->load->library(['ion_auth']);
        $this->load->helper(['url']);

        // Header CORS & JSON Global untuk Flutter APK
        header('Access-Control-Allow-Origin: *');
        header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
        header('Access-Control-Allow-Headers: Content-Type, Authorization, X-Api-Token, X-Requested-With, X-Device-Id, X-Device-Model');
        header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
        header('Pragma: no-cache');

        if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
            http_response_code(200);
            exit;
        }

        $this->ensureDatabaseColumns();
    }

    // =========================================================================
    // HELPER: AUTO-MIGRASI KOLOM API (MENCEGAH HTTP 500 AKIBAT KOLOM HILANG)
    // =========================================================================
    private function ensureDatabaseColumns()
    {
        try {
            if ($this->db->table_exists('master_siswa')) {
                if (!$this->db->field_exists('api_token', 'master_siswa')) {
                    @$this->db->query("ALTER TABLE master_siswa ADD COLUMN api_token VARCHAR(100) NULL DEFAULT NULL");
                }
                if (!$this->db->field_exists('api_token_expired', 'master_siswa')) {
                    @$this->db->query("ALTER TABLE master_siswa ADD COLUMN api_token_expired DATETIME NULL DEFAULT NULL");
                }
                if (!$this->db->field_exists('device_id', 'master_siswa')) {
                    @$this->db->query("ALTER TABLE master_siswa ADD COLUMN device_id VARCHAR(100) NULL DEFAULT NULL");
                }
                if (!$this->db->field_exists('device_model', 'master_siswa')) {
                    @$this->db->query("ALTER TABLE master_siswa ADD COLUMN device_model VARCHAR(100) NULL DEFAULT NULL");
                }
            }

            if ($this->db->table_exists('cbt_durasi_siswa')) {
                if (!$this->db->field_exists('jml_pelanggaran', 'cbt_durasi_siswa')) {
                    @$this->db->query("ALTER TABLE cbt_durasi_siswa ADD COLUMN jml_pelanggaran INT(11) NOT NULL DEFAULT 0");
                }
                if (!$this->db->field_exists('log_pelanggaran', 'cbt_durasi_siswa')) {
                    @$this->db->query("ALTER TABLE cbt_durasi_siswa ADD COLUMN log_pelanggaran TEXT NULL DEFAULT NULL");
                }
            }
        } catch (\Throwable $e) {
            // Abaikan jika hak akses ALTER dibatasi; login tetap aman dengan pengecekan field_exists
        }
    }

    // =========================================================================
    // HELPER: STANDARD JSON RESPONSE & AUTHENTICATION
    // =========================================================================
    private function sendJson($status, $code, $message, $data = null)
    {
        if (ob_get_level() > 0) {
            @ob_clean();
        }

        $response = [
            'status'      => (bool) $status,
            'code'        => (int) $code,
            'message'     => (string) $message,
            'server_time' => date('Y-m-d H:i:s'),
            'timestamp'   => time(),
            'data'        => $data
        ];

        $this->output
            ->set_status_header($code)
            ->set_content_type('application/json', 'utf-8')
            ->set_output(json_encode($response, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES));
    }

    private function getJsonOrPostInput()
    {
        $raw = file_get_contents('php://input');
        $json = json_decode($raw, true);
        if (is_array($json)) {
            return $json;
        }
        return $_POST;
    }

    private function getBearerToken()
    {
        if (!empty($_SERVER['HTTP_X_API_TOKEN'])) {
            return trim((string) $_SERVER['HTTP_X_API_TOKEN']);
        }
        if (!empty($_SERVER['REDIRECT_HTTP_X_API_TOKEN'])) {
            return trim((string) $_SERVER['REDIRECT_HTTP_X_API_TOKEN']);
        }

        $authHeader = '';
        if (!empty($_SERVER['HTTP_AUTHORIZATION'])) {
            $authHeader = $_SERVER['HTTP_AUTHORIZATION'];
        } elseif (!empty($_SERVER['REDIRECT_HTTP_AUTHORIZATION'])) {
            $authHeader = $_SERVER['REDIRECT_HTTP_AUTHORIZATION'];
        } elseif (function_exists('apache_request_headers')) {
            $headers = apache_request_headers();
            if (!empty($headers['X-Api-Token'])) {
                return trim((string) $headers['X-Api-Token']);
            } elseif (!empty($headers['x-api-token'])) {
                return trim((string) $headers['x-api-token']);
            } elseif (!empty($headers['Authorization'])) {
                $authHeader = $headers['Authorization'];
            } elseif (!empty($headers['authorization'])) {
                $authHeader = $headers['authorization'];
            }
        }

        if (preg_match('/Bearer\s(\S+)/i', $authHeader, $matches)) {
            return trim($matches[1]);
        }
        return '';
    }

    private function isMaintenanceActive()
    {
        $flagFile = APPPATH . 'cache/maintenance.json';
        if (is_file($flagFile)) {
            $cfg = json_decode((string) @file_get_contents($flagFile), true);
            if (!empty($cfg['enabled'])) {
                return true;
            }
        }
        return false;
    }

    private function getActiveTpSmt()
    {
        $tp = $this->db->table_exists('master_tp')
            ? $this->db->get_where('master_tp', ['active' => 1])->row()
            : null;
        $smt = $this->db->table_exists('master_smt')
            ? $this->db->get_where('master_smt', ['active' => 1])->row()
            : null;

        return [
            'id_tp'  => $tp ? (int) $tp->id_tp : 0,
            'tahun'  => $tp ? $tp->tahun : '-',
            'id_smt' => $smt ? (int) $smt->id_smt : 0,
            'smt'    => $smt ? $smt->smt : '-'
        ];
    }

    private function resolveFotoUrl($fotoPath)
    {
        if (empty($fotoPath)) {
            return base_url('assets/img/user.jpg');
        }
        if (preg_match('/^https?:\/\//i', $fotoPath)) {
            return $fotoPath;
        }
        return base_url(ltrim($fotoPath, '/'));
    }

    private function normalizeHtmlMediaUrls($html)
    {
        $html = (string) $html;
        if ($html === '') {
            return '';
        }
        $baseUrl = rtrim(base_url(), '/') . '/';
        // Ubah src="uploads/..." atau src="../uploads/..." menjadi URL absolut agar tampil di Flutter
        return preg_replace_callback(
            '/\b(src|href)\s*=\s*(["\'])(?!https?:\/\/|data:|#)([^"\']+)\2/i',
            function ($m) use ($baseUrl) {
                $cleanPath = preg_replace('/^(\.\.\/|\.\/)+/', '', ltrim($m[3], '/'));
                return $m[1] . '=' . $m[2] . $baseUrl . $cleanPath . $m[2];
            },
            $html
        );
    }

    private function authenticateSiswa($requireDeviceMatch = true)
    {
        $token = $this->getBearerToken();
        if ($token === '') {
            $this->sendJson(false, 401, 'Token autentikasi tidak ditemukan. Silakan login kembali.');
            return null;
        }

        if (!$this->db->field_exists('api_token', 'master_siswa')) {
            $this->sendJson(false, 500, 'Kolom api_token belum tersedia di tabel master_siswa.');
            return null;
        }

        $siswa = $this->db->get_where('master_siswa', ['api_token' => $token])->row();
        if (!$siswa) {
            $this->sendJson(false, 401, 'Sesi tidak valid atau akun telah login di perangkat lain.');
            return null;
        }

        if (!empty($siswa->api_token_expired) && strtotime($siswa->api_token_expired) < time()) {
            $this->sendJson(false, 401, 'Masa berlaku sesi telah habis. Silakan login ulang.');
            return null;
        }

        $headerDeviceId = trim((string) ($_SERVER['HTTP_X_DEVICE_ID'] ?? ''));
        if ($requireDeviceMatch && $headerDeviceId !== '' && !empty($siswa->device_id) && $siswa->device_id !== $headerDeviceId) {
            $this->sendJson(false, 403, 'Akses ditolak: Akun ini sedang terikat pada perangkat HP lain.');
            return null;
        }

        return $siswa;
    }

    // =========================================================================
    // DIAGNOSTIK: GET /api/cek_jadwal?username=XXX — CEK JADWAL LANGSUNG DI BROWSER
    // =========================================================================
    public function cek_jadwal()
    {
        $identity = trim((string) $this->input->get('username'));
        if ($identity === '') {
            $this->sendJson(false, 400, 'Tambahkan ?username=USERNAME_SISWA di ujung URL.');
            return;
        }

        $siswa = $this->db->group_start()
            ->where('username', $identity)
            ->or_where('nis', $identity)
            ->group_end()
            ->get('master_siswa')
            ->row();

        if (!$siswa) {
            $this->sendJson(false, 404, 'Siswa dengan username/NIS "' . $identity . '" tidak ditemukan.');
            return;
        }

        $tpSmt  = $this->getActiveTpSmt();
        $profil = $this->buildSiswaProfileData($siswa, $tpSmt);
        $rawJadwal = $this->db->table_exists('cbt_jadwal') ? $this->db->get('cbt_jadwal')->result() : [];

        $this->sendJson(true, 200, 'Diagnostik jadwal siswa.', [
            'server_date_wib'  => date('Y-m-d H:i:s'),
            'tp_smt_aktif'     => $tpSmt,
            'profil_siswa'     => $profil,
            'total_cbt_jadwal' => count($rawJadwal),
            'daftar_cbt_jadwal'=> $rawJadwal
        ]);
    }

    // =========================================================================
    // FASE 1: GET /api/status — CEK KONEKSI, MAINTENANCE & VERSI APK
    // =========================================================================
    public function status()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan GET.');
            return;
        }

        $setting = $this->db->table_exists('setting') ? $this->db->get('setting')->row() : null;
        $tpSmt = $this->getActiveTpSmt();
        $maintenance = $this->isMaintenanceActive();

        $logoUrl = '';
        if ($setting && !empty($setting->logo_kiri)) {
            $logoUrl = base_url(ltrim($setting->logo_kiri, '/'));
        }

        $clientVersionCode = (int) $this->input->get('version_code');
        $forceUpdate = ($clientVersionCode > 0 && $clientVersionCode < $this->minApkVersionCode);

        $this->sendJson(true, 200, $maintenance ? 'Server sedang dalam mode pemeliharaan.' : 'Server CBT siap digunakan.', [
            'system_online'    => !$maintenance,
            'maintenance_mode' => $maintenance,
            'app_name'         => $setting->nama_aplikasi ?? 'CBT Master',
            'school_name'      => $setting->sekolah ?? 'Garuda CBT',
            'school_logo'      => $logoUrl,
            'tahun_pelajaran'  => $tpSmt['tahun'],
            'semester'         => $tpSmt['smt'],
            'min_version_code' => $this->minApkVersionCode,
            'latest_version'   => $this->latestApkVersion,
            'force_update'     => $forceUpdate,
            'apk_download_url' => $this->apkDownloadUrl ?: base_url()
        ]);
    }

    // =========================================================================
    // FASE 2A: POST /api/login — LOGIN PESERTA & SINGLE-DEVICE BINDING
    // =========================================================================
    public function login()
    {
        try {
            if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
                $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan POST.');
                return;
            }

            if ($this->isMaintenanceActive()) {
                $this->sendJson(false, 503, 'Sistem sedang dalam pemeliharaan. Coba beberapa saat lagi.');
                return;
            }

            $input       = $this->getJsonOrPostInput();
            $identity    = trim((string) ($input['username'] ?? $input['nomor_peserta'] ?? ''));
            $password    = (string) ($input['password'] ?? '');
            $deviceId    = trim((string) ($input['device_id'] ?? ($_SERVER['HTTP_X_DEVICE_ID'] ?? '')));
            $deviceModel = substr(trim((string) ($input['device_model'] ?? ($_SERVER['HTTP_X_DEVICE_MODEL'] ?? 'Android Device'))), 0, 95);

            if ($identity === '' || $password === '') {
                $this->sendJson(false, 400, 'Username / Nomor Peserta dan Password wajib diisi.');
                return;
            }

            if ($deviceId === '') {
                $this->sendJson(false, 400, 'Identitas perangkat (device_id) tidak terbaca oleh sistem.');
                return;
            }

            $tpSmt = $this->getActiveTpSmt();

            $this->db->group_start();
            $this->db->where('username', $identity);
            if ($this->db->field_exists('nis', 'master_siswa')) {
                $this->db->or_where('nis', $identity);
            }
            $this->db->group_end();
            $siswa = $this->db->get('master_siswa')->row();

            if (!$siswa && $this->db->table_exists('cbt_nomor_peserta')) {
                $this->db->select('s.*');
                $this->db->from('cbt_nomor_peserta np');
                $this->db->join('master_siswa s', 's.id_siswa = np.id_siswa');
                $this->db->where('np.nomor_peserta', $identity);
                if ($tpSmt['id_tp'] > 0 && $this->db->field_exists('id_tp', 'cbt_nomor_peserta')) {
                    $this->db->where('np.id_tp', $tpSmt['id_tp']);
                }
                $siswa = $this->db->get()->row();
            }

            if (!$siswa) {
                $this->sendJson(false, 401, 'Akun peserta tidak ditemukan.');
                return;
            }

            $passwordValid = false;
            if (isset($siswa->password) && $siswa->password !== '') {
                if ($password === $siswa->password || @password_verify($password, $siswa->password)) {
                    $passwordValid = true;
                }
            }

            if (!$passwordValid && $this->db->table_exists('users')) {
                $userRow = (!empty($siswa->id_user))
                    ? $this->db->get_where('users', ['id' => $siswa->id_user])->row()
                    : $this->db->get_where('users', ['username' => $siswa->username])->row();

                if ($userRow && !empty($userRow->password)) {
                    if (@password_verify($password, $userRow->password)) {
                        $passwordValid = true;
                    } elseif (isset($this->ion_auth) && method_exists($this->ion_auth, 'hash_password_db')) {
                        try {
                            if ($this->ion_auth->hash_password_db($userRow->id, $password)) {
                                $passwordValid = true;
                            }
                        } catch (\Throwable $e) {
                            // Abaikan jika ion_auth gagal memverifikasi
                        }
                    }
                }
            }

            if (!$passwordValid) {
                $this->sendJson(false, 401, 'Password yang Anda masukkan salah.');
                return;
            }

            $tokenAktif = !empty($siswa->api_token)
                && !empty($siswa->api_token_expired)
                && strtotime($siswa->api_token_expired) > time();

            if ($tokenAktif && !empty($siswa->device_id) && $siswa->device_id !== $deviceId) {
                $perangkatLama = !empty($siswa->device_model) ? $siswa->device_model : 'perangkat lain';
                $this->sendJson(
                    false,
                    403,
                    'Akun Anda sedang aktif di ' . $perangkatLama . '. Hubungi Proktor/Pengawas untuk reset login jika ingin pindah HP.'
                );
                return;
            }

            $newToken  = bin2hex(random_bytes(32));
            $expiredAt = date('Y-m-d H:i:s', time() + ($this->tokenTtlHours * 3600));

            $updatePayload = [];
            if ($this->db->field_exists('api_token', 'master_siswa')) {
                $updatePayload['api_token'] = $newToken;
            }
            if ($this->db->field_exists('api_token_expired', 'master_siswa')) {
                $updatePayload['api_token_expired'] = $expiredAt;
            }
            if ($this->db->field_exists('device_id', 'master_siswa')) {
                $updatePayload['device_id'] = $deviceId;
            }
            if ($this->db->field_exists('device_model', 'master_siswa')) {
                $updatePayload['device_model'] = $deviceModel;
            }

            if (!empty($updatePayload)) {
                $updated = $this->db->where('id_siswa', $siswa->id_siswa)->update('master_siswa', $updatePayload);
                if (!$updated) {
                    $dbErr = $this->db->error();
                    $this->sendJson(false, 500, 'Gagal menyimpan sesi login ke database: ' . ($dbErr['message'] ?? 'Unknown DB error'));
                    return;
                }
            }

            $profil = $this->buildSiswaProfileData($siswa, $tpSmt);

            $this->sendJson(true, 200, 'Login berhasil.', [
                'access_token' => $newToken,
                'token_type'   => 'Bearer',
                'expires_at'   => $expiredAt,
                'profile'      => $profil
            ]);
        } catch (\Throwable $e) {
            $this->sendJson(false, 500, 'Server Login Error: ' . $e->getMessage() . ' (Line ' . $e->getLine() . ')');
        }
    }

    // =========================================================================
    // FASE 2B: GET /api/dashboard — PROFIL, UJIAN AKTIF, MENDATANG & RIWAYAT
    // =========================================================================
    public function dashboard()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan GET.');
            return;
        }

        $siswa = $this->authenticateSiswa(true);
        if (!$siswa) {
            return;
        }

        $tpSmt  = $this->getActiveTpSmt();
        $profil = $this->buildSiswaProfileData($siswa, $tpSmt);
        $idKelasSiswa = (int) $profil['id_kelas'];

        $allJadwal = $this->fetchActiveJadwalList($tpSmt);
        if (empty($allJadwal)) {
            $allJadwal = $this->fetchActiveJadwalList(['id_tp' => 0, 'id_smt' => 0]);
        }

        $durasiMap = [];
        if ($this->db->table_exists('cbt_durasi_siswa')) {
            $durasiRows = $this->db->get_where('cbt_durasi_siswa', ['id_siswa' => $siswa->id_siswa])->result();
            foreach ($durasiRows as $dr) {
                $durasiMap[(int) $dr->id_jadwal] = $dr;
            }
        }

        $todayStr      = date('Y-m-d');
        $nowTimestamp  = time();
        $activeExams   = [];
        $upcomingExams = [];
        $examHistory   = [];

        foreach ($allJadwal as $j) {
            if ($idKelasSiswa > 0 && !$this->isKelasAllowedInBank($idKelasSiswa, $j->bank_kelas ?? '', $j->bank_level ?? null, $profil['level_kelas'] ?? null)) {
                continue;
            }

            $totalSoal = (int) ($j->tampil_pg ?? 0)
                       + (int) ($j->tampil_kompleks ?? 0)
                       + (int) ($j->tampil_jodohkan ?? 0)
                       + (int) ($j->tampil_isian ?? 0)
                       + (int) ($j->tampil_esai ?? 0);

            $durasi = $durasiMap[(int) $j->id_jadwal] ?? null;
            $isFinished = ($durasi && ((string) $durasi->status === '2' || !empty($durasi->selesai)));
            $isInProgress = ($durasi && !$isFinished && !empty($durasi->mulai) && (int) ($durasi->reset ?? 0) === 0);

            $statusLabel = 'BELUM_MULAI';
            if ($isFinished) {
                $statusLabel = 'SELESAI';
            } elseif ($isInProgress) {
                $statusLabel = 'SEDANG_DIKERJAKAN';
            }

            $tglMulaiStr   = substr((string) ($j->tgl_mulai ?? ''), 0, 10);
            $tglSelesaiStr = substr((string) ($j->tgl_selesai ?? ''), 0, 10);
            $durasiMenit   = (int) ($j->durasi_ujian ?? 0);

            $item = [
                'id_jadwal'         => (int) $j->id_jadwal,
                'id_bank'           => (int) $j->id_bank,
                'kode_bank'         => $j->bank_kode ?? '-',
                'nama_mapel'        => $j->nama_mapel ?? 'Mata Pelajaran',
                'mapel'             => $j->nama_mapel ?? 'Mata Pelajaran',
                'kode_mapel'        => $j->kode_mapel ?? '',
                'jenis_ujian'       => $j->nama_jenis ?? 'Ujian',
                'nama_ujian'        => $j->nama_jenis ?? 'Ujian',
                'tgl_mulai'         => $tglMulaiStr,
                'tgl_selesai'       => $tglSelesaiStr,
                'jam_ke'            => ((int) ($j->jam_ke ?? 0) === 0) ? 1 : (int) $j->jam_ke,
                'durasi_menit'      => $durasiMenit,
                'durasi'            => $durasiMenit,
                'jumlah_soal'       => $totalSoal,
                'wajib_token'       => ((string) ($j->token ?? '0') === '1'),
                'status_ujian'      => $statusLabel,
                'status_pengerjaan' => $statusLabel,
                'waktu_mulai_sesi'  => $profil['sesi_mulai'],
                'waktu_akhir_sesi'  => $profil['sesi_akhir']
            ];

            if ($isFinished) {
                $item['waktu_selesai_siswa'] = $durasi->selesai ?? null;
                $examHistory[] = $item;
            } elseif ($tglMulaiStr !== '' && $tglMulaiStr > $todayStr) {
                $upcomingExams[] = $item;
            } elseif ($tglSelesaiStr !== '' && $tglSelesaiStr < $todayStr) {
                $item['status_ujian']      = 'BERAKHIR';
                $item['status_pengerjaan'] = 'BERAKHIR';
                $examHistory[] = $item;
            } else {
                $sesiMulaiTs = strtotime($todayStr . ' ' . $profil['sesi_mulai']);
                $sesiAkhirTs = strtotime($todayStr . ' ' . $profil['sesi_akhir']);

                $canStart = true;
                $lockReason = '';
                if ($profil['id_ruang'] <= 0 || $profil['id_sesi'] <= 0) {
                    $canStart = false;
                    $lockReason = 'Ruang atau sesi ujian belum diatur oleh Panitia.';
                } elseif ($nowTimestamp < $sesiMulaiTs) {
                    $canStart = false;
                    $lockReason = 'Sesi ujian dimulai pukul ' . substr($profil['sesi_mulai'], 0, 5) . ' WIB.';
                } elseif ($nowTimestamp > $sesiAkhirTs) {
                    $canStart = false;
                    $lockReason = 'Waktu sesi ujian hari ini telah berakhir.';
                }

                $item['can_start']   = $canStart;
                $item['lock_reason'] = $lockReason;
                if ($lockReason !== '') {
                    $item['status_pengerjaan'] = $lockReason;
                }
                $activeExams[] = $item;
            }
        }

        $debugMsg = 'Data dashboard dimuat (Aktif: ' . count($activeExams) . ', Mendatang: ' . count($upcomingExams) . ', KelasID: ' . $idKelasSiswa . ').';

        $this->sendJson(true, 200, $debugMsg, [
            'profile'         => $profil,
            'active_exams'    => $activeExams,
            'upcoming_exams'  => $upcomingExams,
            'exam_history'    => $examHistory,
            'ujian_aktif'     => $activeExams,
            'ujian_mendatang' => $upcomingExams,
            'riwayat'         => $examHistory
        ]);
    }

    private function fetchActiveJadwalList($tpSmt)
    {
        $selectCols = '
            j.*,
            b.bank_kode, b.bank_kelas, b.tampil_pg, b.tampil_kompleks, b.tampil_jodohkan, b.tampil_isian, b.tampil_esai,
            m.nama_mapel, m.kode AS kode_mapel,
            jn.nama_jenis, jn.kode_jenis
        ';
        if ($this->db->table_exists('cbt_bank_soal') && $this->db->field_exists('bank_level', 'cbt_bank_soal')) {
            $selectCols .= ', b.bank_level';
        }

        $this->db->select($selectCols);
        $this->db->from('cbt_jadwal j');
        $this->db->join('cbt_bank_soal b', 'b.id_bank = j.id_bank', 'left');
        $this->db->join('master_mapel m', 'm.id_mapel = b.bank_mapel_id', 'left');
        $this->db->join('cbt_jenis jn', 'jn.id_jenis = j.id_jenis', 'left');
        if (!empty($tpSmt['id_tp']) && (int) $tpSmt['id_tp'] > 0 && $this->db->field_exists('id_tp', 'cbt_jadwal')) {
            $this->db->where('j.id_tp', (int) $tpSmt['id_tp']);
        }
        if (!empty($tpSmt['id_smt']) && (int) $tpSmt['id_smt'] > 0 && $this->db->field_exists('id_smt', 'cbt_jadwal')) {
            $this->db->where('j.id_smt', (int) $tpSmt['id_smt']);
        }
        $this->db->where('j.status', '1');
        $this->db->order_by('j.tgl_mulai', 'ASC');
        $this->db->order_by('j.jam_ke', 'ASC');
        return $this->db->get()->result();
    }

    // =========================================================================
    // FASE 3A: GET /api/detail_ujian?id_jadwal=X — DETAIL, PENGAWAS & ABSENSI
    // =========================================================================
    public function detail_ujian()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan GET.');
            return;
        }

        $siswa = $this->authenticateSiswa(true);
        if (!$siswa) {
            return;
        }

        $idJadwal = (int) $this->input->get('id_jadwal');
        if ($idJadwal <= 0) {
            $this->sendJson(false, 400, 'Parameter id_jadwal wajib diisi.');
            return;
        }

        $tpSmt  = $this->getActiveTpSmt();
        $profil = $this->buildSiswaProfileData($siswa, $tpSmt);
        $jadwal = $this->getJadwalDetailRow($idJadwal);

        if (!$jadwal || (string) $jadwal->status !== '1') {
            $this->sendJson(false, 404, 'Jadwal ujian tidak ditemukan atau sudah dinonaktifkan.');
            return;
        }

        if ((int) $profil['id_kelas'] > 0 && !$this->isKelasAllowedInBank((int) $profil['id_kelas'], $jadwal->bank_kelas ?? '', $jadwal->bank_level ?? null, $profil['level_kelas'] ?? null)) {
            $this->sendJson(false, 403, 'Anda tidak terdaftar sebagai peserta pada jadwal ujian ini.');
            return;
        }

        // Ambil nama pengawas ruang dari cbt_pengawas
        $namaPengawas = '-';
        if ($this->db->table_exists('cbt_pengawas') && $profil['id_ruang'] > 0) {
            $this->db->where('id_jadwal', $idJadwal);
            if ($this->db->field_exists('id_ruang', 'cbt_pengawas')) {
                $this->db->where('id_ruang', $profil['id_ruang']);
            }
            if ($profil['id_sesi'] > 0 && $this->db->field_exists('id_sesi', 'cbt_pengawas')) {
                $this->db->where('id_sesi', $profil['id_sesi']);
            }
            $pwRow = $this->db->get('cbt_pengawas')->row();
            if ($pwRow && !empty($pwRow->id_guru) && $this->db->table_exists('master_guru')) {
                $guruIds = array_filter(array_map('trim', explode(',', (string) $pwRow->id_guru)));
                if (!empty($guruIds)) {
                    $gurus = $this->db->where_in('id_guru', $guruIds)->get('master_guru')->result();
                    $names = array_map(function ($g) { return $g->nama_guru; }, $gurus);
                    if (!empty($names)) {
                        $namaPengawas = implode(', ', $names);
                    }
                }
            }
        }

        // Cek status verifikasi absensi (jika tabel cbt_absensi & absensi_config.json aktif)
        $absensiStatus = $this->checkAbsensiGateForApk($siswa, $idJadwal);

        $totalSoal = (int) ($jadwal->tampil_pg ?? 0)
                   + (int) ($jadwal->tampil_kompleks ?? 0)
                   + (int) ($jadwal->tampil_jodohkan ?? 0)
                   + (int) ($jadwal->tampil_isian ?? 0)
                   + (int) ($jadwal->tampil_esai ?? 0);

        $durasi = $this->db->table_exists('cbt_durasi_siswa')
            ? $this->db->get_where('cbt_durasi_siswa', ['id_jadwal' => $idJadwal, 'id_siswa' => $siswa->id_siswa])->row()
            : null;

        $isInProgress = ($durasi && (string) ($durasi->status ?? '') !== '2' && empty($durasi->selesai) && !empty($durasi->mulai) && (int) ($durasi->reset ?? 0) === 0);

        $this->sendJson(true, 200, 'Detail ujian berhasil dimuat.', [
            'id_jadwal'          => $idJadwal,
            'nama_mapel'         => $jadwal->nama_mapel ?? 'Mata Pelajaran',
            'jenis_ujian'        => $jadwal->nama_jenis ?? 'Ujian',
            'kode_bank'          => $jadwal->bank_kode ?? '-',
            'jumlah_soal'        => $totalSoal,
            'durasi_menit'       => (int) ($jadwal->durasi_ujian ?? 0),
            'tgl_mulai'          => substr((string) ($jadwal->tgl_mulai ?? ''), 0, 10),
            'tgl_selesai'        => substr((string) ($jadwal->tgl_selesai ?? ''), 0, 10),
            'ruang'              => $profil['nama_ruang'],
            'sesi'               => $profil['nama_sesi'],
            'waktu_sesi'         => substr($profil['sesi_mulai'], 0, 5) . ' - ' . substr($profil['sesi_akhir'], 0, 5) . ' WIB',
            'pengawas'           => $namaPengawas,
            'wajib_token'        => ((string) ($jadwal->token ?? '0') === '1'),
            'is_in_progress'     => $isInProgress,
            'proctor_verified'   => $absensiStatus['allowed'],
            'proctor_message'    => $absensiStatus['reason'],
            'tata_tertib'        => [
                'Jangan keluar atau meminimalkan aplikasi selama ujian berlangsung.',
                'Fitur screenshot, split-screen, dan perpindahan aplikasi dikunci otomatis.',
                'Setiap jawaban tersimpan otomatis di perangkat dan disinkronkan ke server.',
                'Ujian otomatis berakhir dan terkirim apabila batas waktu telah habis.'
            ]
        ]);
    }

    // =========================================================================
    // FASE 3B: POST /api/mulai_ujian — VALIDASI TOKEN, MULAI TIMER & AMBIL SOAL
    // =========================================================================
    public function mulai_ujian()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan POST.');
            return;
        }

        $siswa = $this->authenticateSiswa(true);
        if (!$siswa) {
            return;
        }

        $input      = $this->getJsonOrPostInput();
        $idJadwal   = (int) ($input['id_jadwal'] ?? 0);
        $inputToken = strtoupper(trim((string) ($input['token'] ?? '')));

        if ($idJadwal <= 0) {
            $this->sendJson(false, 400, 'ID Jadwal ujian tidak valid.');
            return;
        }

        $tpSmt  = $this->getActiveTpSmt();
        $profil = $this->buildSiswaProfileData($siswa, $tpSmt);
        $jadwal = $this->getJadwalDetailRow($idJadwal);

        if (!$jadwal || (string) $jadwal->status !== '1') {
            $this->sendJson(false, 404, 'Jadwal ujian tidak ditemukan atau tidak aktif.');
            return;
        }

        if ((int) $profil['id_kelas'] > 0 && !$this->isKelasAllowedInBank((int) $profil['id_kelas'], $jadwal->bank_kelas ?? '', $jadwal->bank_level ?? null, $profil['level_kelas'] ?? null)) {
            $this->sendJson(false, 403, 'Kelas Anda tidak terdaftar pada ujian ini.');
            return;
        }

        // Validasi tanggal & sesi
        $todayStr      = date('Y-m-d');
        $tglMulaiStr   = substr((string) ($jadwal->tgl_mulai ?? ''), 0, 10);
        $tglSelesaiStr = substr((string) ($jadwal->tgl_selesai ?? ''), 0, 10);
        if (($tglMulaiStr !== '' && $todayStr < $tglMulaiStr) || ($tglSelesaiStr !== '' && $todayStr > $tglSelesaiStr)) {
            $this->sendJson(false, 403, 'Ujian tidak berada pada rentang tanggal pelaksanaan.');
            return;
        }

        // Validasi gerbang absensi pengawas (jika diaktifkan di web)
        $absensiGate = $this->checkAbsensiGateForApk($siswa, $idJadwal);
        if (!$absensiGate['allowed']) {
            $this->sendJson(false, 403, $absensiGate['reason']);
            return;
        }

        // Cek apakah peserta sudah pernah memulai atau menyelesaikan ujian ini
        $durasi = $this->db->get_where('cbt_durasi_siswa', [
            'id_jadwal' => $idJadwal,
            'id_siswa'  => $siswa->id_siswa
        ])->row();

        if ($durasi && ((string) ($durasi->status ?? '') === '2' || !empty($durasi->selesai))) {
            $this->sendJson(false, 403, 'Anda sudah menyelesaikan ujian ini.');
            return;
        }

        $isFreshStart = (!$durasi || empty($durasi->mulai) || (int) ($durasi->reset ?? 0) === 1);

        // Validasi Token Ujian (wajib jika jadwal mewajibkan token & belum berstatus lanjutkan)
        if ($isFreshStart && (string) ($jadwal->token ?? '0') === '1') {
            $tokenRow = $this->db->table_exists('cbt_token') ? $this->db->get('cbt_token')->row() : null;
            $validToken = $tokenRow ? strtoupper(trim((string) $tokenRow->token)) : '';
            if ($validToken !== '' && $inputToken !== $validToken) {
                $this->sendJson(false, 403, 'Token ujian salah atau sudah diperbarui oleh Proktor.');
                return;
            }
        }

        $nowStr = date('Y-m-d H:i:s');
        $durasiMenit = (int) ($jadwal->durasi_ujian ?? 60);

        // Inisialisasi atau perbarui cbt_durasi_siswa
        if (!$durasi) {
            $insertDurasi = [
                'id_siswa'  => $siswa->id_siswa,
                'id_jadwal' => $idJadwal,
                'status'    => '1',
                'mulai'     => $nowStr
            ];
            if ($this->db->field_exists('lama_ujian', 'cbt_durasi_siswa')) {
                $insertDurasi['lama_ujian'] = '00:00:00';
            }
            if ($this->db->field_exists('reset', 'cbt_durasi_siswa')) {
                $insertDurasi['reset'] = 0;
            }
            $this->db->insert('cbt_durasi_siswa', $insertDurasi);
            $durasi = $this->db->get_where('cbt_durasi_siswa', ['id_jadwal' => $idJadwal, 'id_siswa' => $siswa->id_siswa])->row();
        } elseif ($isFreshStart) {
            $updateDurasi = [
                'status' => '1',
                'mulai'  => $nowStr
            ];
            if ($this->db->field_exists('lama_ujian', 'cbt_durasi_siswa')) {
                $updateDurasi['lama_ujian'] = '00:00:00';
            }
            if ($this->db->field_exists('reset', 'cbt_durasi_siswa')) {
                $updateDurasi['reset'] = 0;
            }
            $this->db->where('id_durasi', $durasi->id_durasi)->update('cbt_durasi_siswa', $updateDurasi);
            $durasi->mulai = $nowStr;
        }

        // Catat kehadiran otomatis di cbt_absensi jika tabel tersedia
        if ($this->db->table_exists('cbt_absensi')) {
            $absRow = $this->db->get_where('cbt_absensi', ['id_jadwal' => $idJadwal, 'id_siswa' => $siswa->id_siswa])->row();
            $absPayload = [
                'id_jadwal'        => $idJadwal,
                'id_siswa'         => $siswa->id_siswa,
                'id_ruang'         => $profil['id_ruang'] ?: null,
                'id_sesi'          => $profil['id_sesi'] ?: null,
                'is_verified'      => 1,
                'status_kehadiran' => 'HADIR',
                'waktu_absen'      => !empty($absRow->waktu_absen) ? $absRow->waktu_absen : $nowStr,
                'ip_address'       => $_SERVER['REMOTE_ADDR'] ?? '0.0.0.0',
                'user_agent'       => substr('CBT-Master-APK/' . ($siswa->device_model ?? 'Android'), 0, 190),
                'updated_at'       => $nowStr
            ];
            if ($absRow) {
                $this->db->where('id_absensi', $absRow->id_absensi)->update('cbt_absensi', $absPayload);
            } else {
                $this->db->insert('cbt_absensi', $absPayload);
            }
        }

        // Hitung sisa waktu server-based (terkunci oleh durasi ujian & batas akhir sesi)
        $startTs      = strtotime($durasi->mulai);
        $examEndTs    = $startTs + ($durasiMenit * 60);
        $sessionEndTs = strtotime($todayStr . ' ' . $profil['sesi_akhir']);
        $deadlineTs   = ($sessionEndTs > $startTs) ? min($examEndTs, $sessionEndTs) : $examEndTs;
        $remainingSec = max(0, $deadlineTs - time());

        if ($remainingSec <= 0) {
            $this->finalizeExamSubmission($siswa->id_siswa, $idJadwal);
            $this->sendJson(false, 403, 'Waktu pengerjaan ujian Anda telah habis.');
            return;
        }

        // Ambil atau buat paket soal siswa di cbt_soal_siswa
        $questions = $this->getOrGenerateSoalSiswa($siswa->id_siswa, $jadwal);

        $this->sendJson(true, 200, 'Ujian berhasil dimulai.', [
            'id_jadwal'         => $idJadwal,
            'nama_mapel'        => $jadwal->nama_mapel ?? 'Mata Pelajaran',
            'durasi_menit'      => $durasiMenit,
            'started_at'        => $durasi->mulai,
            'deadline_at'       => date('Y-m-d H:i:s', $deadlineTs),
            'remaining_seconds' => $remainingSec,
            'jml_pelanggaran'   => (int) ($durasi->jml_pelanggaran ?? 0),
            'total_soal'        => count($questions),
            'questions'         => $questions
        ]);
    }

    // =========================================================================
    // FASE 4A: POST /api/simpan_jawaban & /api/batch_jawaban — AUTOSAVE JAWABAN
    // =========================================================================
    public function simpan_jawaban()
    {
        $this->batch_jawaban();
    }

    public function batch_jawaban()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan POST.');
            return;
        }

        $siswa = $this->authenticateSiswa(true);
        if (!$siswa) {
            return;
        }

        $input    = $this->getJsonOrPostInput();
        $idJadwal = (int) ($input['id_jadwal'] ?? 0);
        $answers  = $input['answers'] ?? ($input['jawaban'] ?? []);

        if ($idJadwal <= 0) {
            $this->sendJson(false, 400, 'ID Jadwal tidak valid.');
            return;
        }

        $jadwal = $this->getJadwalDetailRow($idJadwal);
        $durasi = $this->db->get_where('cbt_durasi_siswa', [
            'id_jadwal' => $idJadwal,
            'id_siswa'  => $siswa->id_siswa
        ])->row();

        if (!$jadwal || !$durasi || empty($durasi->mulai)) {
            $this->sendJson(false, 404, 'Sesi ujian aktif tidak ditemukan.');
            return;
        }

        if ((string) ($durasi->status ?? '') === '2' || !empty($durasi->selesai)) {
            $this->sendJson(false, 403, 'Ujian sudah berstatus selesai. Jawaban tidak dapat diubah lagi.', [
                'force_finish'      => true,
                'remaining_seconds' => 0
            ]);
            return;
        }

        // Cek batas waktu server
        $tpSmt        = $this->getActiveTpSmt();
        $profil       = $this->buildSiswaProfileData($siswa, $tpSmt);
        $startTs      = strtotime($durasi->mulai);
        $examEndTs    = $startTs + ((int) ($jadwal->durasi_ujian ?? 60) * 60);
        $sessionEndTs = strtotime(date('Y-m-d') . ' ' . $profil['sesi_akhir']);
        $deadlineTs   = ($sessionEndTs > $startTs) ? min($examEndTs, $sessionEndTs) : $examEndTs;
        $remainingSec = max(0, $deadlineTs - time());

        // Simpan seluruh antrean jawaban (batch) ke cbt_soal_siswa
        $savedCount = 0;
        if (is_array($answers) && $this->db->table_exists('cbt_soal_siswa')) {
            $hasRaguCol = $this->db->field_exists('ragu', 'cbt_soal_siswa');
            foreach ($answers as $ans) {
                if (!is_array($ans)) {
                    continue;
                }
                $idSoal = (int) ($ans['id_soal'] ?? 0);
                if ($idSoal <= 0) {
                    continue;
                }
                $jawabanSiswa = $ans['jawaban'] ?? '';
                if (is_array($jawabanSiswa)) {
                    $jawabanSiswa = json_encode($jawabanSiswa, JSON_UNESCAPED_UNICODE);
                } else {
                    $jawabanSiswa = trim((string) $jawabanSiswa);
                }

                $updateRow = [
                    'jawaban_siswa' => $jawabanSiswa
                ];
                if ($hasRaguCol && isset($ans['ragu'])) {
                    $updateRow['ragu'] = (int) ((bool) $ans['ragu']);
                }

                $this->db->where([
                    'id_jadwal' => $idJadwal,
                    'id_siswa'  => $siswa->id_siswa,
                    'id_soal'   => $idSoal
                ])->update('cbt_soal_siswa', $updateRow);

                $savedCount++;
            }
        }

        // Perbarui lama_ujian di cbt_durasi_siswa
        $elapsedSec = max(0, time() - $startTs);
        $lamaFormat = gmdate('H:i:s', $elapsedSec);
        if ($this->db->field_exists('lama_ujian', 'cbt_durasi_siswa')) {
            $this->db->where('id_durasi', $durasi->id_durasi)->update('cbt_durasi_siswa', [
                'lama_ujian' => $lamaFormat
            ]);
        }

        // Jika waktu habis saat sinkronisasi, otomatis selesaikan ujian
        if ($remainingSec <= 0) {
            $summary = $this->finalizeExamSubmission($siswa->id_siswa, $idJadwal);
            $this->sendJson(true, 200, 'Waktu ujian habis. Jawaban otomatis dikunci dan dikirim.', [
                'saved_count'       => $savedCount,
                'remaining_seconds' => 0,
                'force_finish'      => true,
                'summary'           => $summary
            ]);
            return;
        }

        $this->sendJson(true, 200, 'Jawaban berhasil disinkronkan.', [
            'saved_count'       => $savedCount,
            'remaining_seconds' => $remainingSec,
            'force_finish'      => false
        ]);
    }

    // =========================================================================
    // FASE 4B: POST /api/lapor_pelanggaran — CATAT SISWA KELUAR APP / PINNING
    // =========================================================================
    public function lapor_pelanggaran()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan POST.');
            return;
        }

        $siswa = $this->authenticateSiswa(true);
        if (!$siswa) {
            return;
        }

        $input    = $this->getJsonOrPostInput();
        $idJadwal = (int) ($input['id_jadwal'] ?? 0);
        $jenis    = substr(trim((string) ($input['jenis'] ?? ($input['jenis_pelanggaran'] ?? 'KELUAR_APLIKASI'))), 0, 50);
        $detail   = substr(trim((string) ($input['detail'] ?? 'Peserta berpindah aplikasi / melepas penguncian layar.')), 0, 200);

        if ($idJadwal <= 0) {
            $this->sendJson(false, 400, 'ID Jadwal tidak valid.');
            return;
        }

        $durasi = $this->db->get_where('cbt_durasi_siswa', [
            'id_jadwal' => $idJadwal,
            'id_siswa'  => $siswa->id_siswa
        ])->row();

        if (!$durasi) {
            $this->sendJson(false, 404, 'Sesi ujian tidak ditemukan.');
            return;
        }

        $jmlBaru = ((int) ($durasi->jml_pelanggaran ?? 0)) + 1;
        $logs = [];
        if (!empty($durasi->log_pelanggaran)) {
            $decoded = json_decode($durasi->log_pelanggaran, true);
            if (is_array($decoded)) {
                $logs = $decoded;
            }
        }
        $logs[] = [
            'ke'     => $jmlBaru,
            'waktu'  => date('Y-m-d H:i:s'),
            'jenis'  => $jenis,
            'detail' => $detail
        ];

        $updatePelanggaran = [];
        if ($this->db->field_exists('jml_pelanggaran', 'cbt_durasi_siswa')) {
            $updatePelanggaran['jml_pelanggaran'] = $jmlBaru;
        }
        if ($this->db->field_exists('log_pelanggaran', 'cbt_durasi_siswa')) {
            $updatePelanggaran['log_pelanggaran'] = json_encode($logs, JSON_UNESCAPED_UNICODE);
        }
        if (!empty($updatePelanggaran)) {
            $this->db->where('id_durasi', $durasi->id_durasi)->update('cbt_durasi_siswa', $updatePelanggaran);
        }

        $this->sendJson(true, 200, 'Log pelanggaran tercatat.', [
            'jml_pelanggaran' => $jmlBaru
        ]);
    }

    // =========================================================================
    // FASE 4C: POST /api/submit_ujian — AKHIRI UJIAN & HITUNG NILAI OTOMATIS
    // =========================================================================
    public function submit_ujian()
    {
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
            $this->sendJson(false, 405, 'Metode tidak diizinkan. Gunakan POST.');
            return;
        }

        $siswa = $this->authenticateSiswa(true);
        if (!$siswa) {
            return;
        }

        $input    = $this->getJsonOrPostInput();
        $idJadwal = (int) ($input['id_jadwal'] ?? 0);
        $answers  = $input['answers'] ?? ($input['jawaban'] ?? []);

        if ($idJadwal <= 0) {
            $this->sendJson(false, 400, 'ID Jadwal tidak valid.');
            return;
        }

        // Simpan jawaban terakhir yang dikirim bersamaan dengan tombol submit
        if (is_array($answers) && !empty($answers) && $this->db->table_exists('cbt_soal_siswa')) {
            foreach ($answers as $ans) {
                if (!is_array($ans) || empty($ans['id_soal'])) {
                    continue;
                }
                $jawabanSiswa = is_array($ans['jawaban'] ?? '')
                    ? json_encode($ans['jawaban'], JSON_UNESCAPED_UNICODE)
                    : trim((string) ($ans['jawaban'] ?? ''));

                $this->db->where([
                    'id_jadwal' => $idJadwal,
                    'id_siswa'  => $siswa->id_siswa,
                    'id_soal'   => (int) $ans['id_soal']
                ])->update('cbt_soal_siswa', [
                    'jawaban_siswa' => $jawabanSiswa
                ]);
            }
        }

        $summary = $this->finalizeExamSubmission($siswa->id_siswa, $idJadwal);

        $this->sendJson(true, 200, 'Ujian berhasil dikirim dan diselesaikan.', $summary);
    }

    // =========================================================================
    // INTERNAL HELPERS: PAKET SOAL, ABSENSI GATE & SCORING
    // =========================================================================
    private function getJadwalDetailRow($idJadwal)
    {
        $selectCols = '
            j.*,
            b.bank_kode, b.bank_kelas, b.tampil_pg, b.tampil_kompleks, b.tampil_jodohkan, b.tampil_isian, b.tampil_esai,
            b.bobot_pg, b.bobot_kompleks, b.bobot_jodohkan, b.bobot_isian, b.bobot_esai,
            m.nama_mapel, jn.nama_jenis
        ';
        if ($this->db->table_exists('cbt_bank_soal') && $this->db->field_exists('bank_level', 'cbt_bank_soal')) {
            $selectCols .= ', b.bank_level';
        }
        $this->db->select($selectCols);
        $this->db->from('cbt_jadwal j');
        $this->db->join('cbt_bank_soal b', 'b.id_bank = j.id_bank', 'left');
        $this->db->join('master_mapel m', 'm.id_mapel = b.bank_mapel_id', 'left');
        $this->db->join('cbt_jenis jn', 'jn.id_jenis = j.id_jenis', 'left');
        $this->db->where('j.id_jadwal', $idJadwal);
        return $this->db->get()->row();
    }

    private function isKelasAllowedInBank($idKelasSiswa, $bankKelasRaw, $bankLevel = null, $levelKelasSiswa = null)
    {
        if ($idKelasSiswa <= 0) {
            return true;
        }
        $rawStr = trim((string) $bankKelasRaw);
        if ($rawStr === '' || $rawStr === 'all' || $rawStr === '0' || $rawStr === 'N;' || $rawStr === 'b:0;' || $rawStr === 'a:0:{}' || $rawStr === '[]') {
            if (!empty($bankLevel) && !empty($levelKelasSiswa) && (string) $bankLevel !== '0' && (string) $bankLevel !== 'all') {
                return ((string) $bankLevel === (string) $levelKelasSiswa);
            }
            return true;
        }
        $kelasBank = @unserialize($rawStr);
        if (!is_array($kelasBank)) {
            $kelasBank = json_decode($rawStr, true);
        }
        if (!is_array($kelasBank) || empty($kelasBank)) {
            return true;
        }
        foreach ($kelasBank as $kb) {
            if (is_object($kb)) {
                $kb = (array) $kb;
            }
            if (is_array($kb)) {
                $val = $kb['kelas_id'] ?? ($kb['id_kelas'] ?? null);
                if ((string) $val === 'all' || (int) $val === $idKelasSiswa) {
                    return true;
                }
            } elseif ((string) $kb === 'all' || (int) $kb === $idKelasSiswa) {
                return true;
            }
        }
        return false;
    }

    private function checkAbsensiGateForApk($siswa, $idJadwal)
    {
        $cfgFile = APPPATH . 'cache/absensi_config.json';
        if (!is_file($cfgFile) || !$this->db->table_exists('cbt_absensi')) {
            return ['allowed' => true, 'reason' => ''];
        }

        $cfg = json_decode((string) @file_get_contents($cfgFile), true);
        if (!is_array($cfg)) {
            return ['allowed' => true, 'reason' => ''];
        }

        $mode = $cfg['jadwal_overrides'][(string) $idJadwal] ?? 'default';
        $requireProctor = !empty($cfg['require_proctor']);
        if ($mode === 'mandiri' || $mode === 'wifi_ttd') {
            $requireProctor = false;
        } elseif ($mode === 'strict') {
            $requireProctor = true;
        }

        if (!$requireProctor) {
            return ['allowed' => true, 'reason' => ''];
        }

        $absensi = $this->db->get_where('cbt_absensi', [
            'id_jadwal' => $idJadwal,
            'id_siswa'  => $siswa->id_siswa
        ])->row();

        if ($absensi && in_array($absensi->status_kehadiran, ['SAKIT', 'IZIN', 'ALPA'], true)) {
            return [
                'allowed' => false,
                'reason'  => 'Status Anda tercatat ' . $absensi->status_kehadiran . ' oleh Pengawas Ruang.'
            ];
        }

        if (!$absensi || (int) $absensi->is_verified !== 1) {
            return [
                'allowed' => false,
                'reason'  => 'Menunggu verifikasi kehadiran fisik oleh Pengawas Ruang.'
            ];
        }

        return ['allowed' => true, 'reason' => ''];
    }

    private function getOrGenerateSoalSiswa($idSiswa, $jadwal)
    {
        $idJadwal = (int) $jadwal->id_jadwal;
        $idBank   = (int) $jadwal->id_bank;

        $existingRows = $this->db
            ->where(['id_jadwal' => $idJadwal, 'id_siswa' => $idSiswa])
            ->order_by('no_soal_alias', 'ASC')
            ->get('cbt_soal_siswa')
            ->result();

        // Jika paket soal siswa belum dibuat di cbt_soal_siswa, generate dari cbt_soal
        if (empty($existingRows) && $this->db->table_exists('cbt_soal')) {
            $acakSoal = ((string) ($jadwal->acak_soal ?? '0') === '1');
            $acakOpsi = ((string) ($jadwal->acak_opsi ?? '0') === '1');

            $jenisQuota = [
                1 => (int) ($jadwal->tampil_pg ?? 0),
                2 => (int) ($jadwal->tampil_kompleks ?? 0),
                3 => (int) ($jadwal->tampil_jodohkan ?? 0),
                4 => (int) ($jadwal->tampil_isian ?? 0),
                5 => (int) ($jadwal->tampil_esai ?? 0)
            ];

            $selectedSoals = [];
            foreach ($jenisQuota as $jenisId => $limit) {
                if ($limit <= 0) {
                    continue;
                }
                $this->db->where('id_bank', $idBank);
                if ($this->db->field_exists('jenis', 'cbt_soal')) {
                    $this->db->where('jenis', $jenisId);
                }
                if ($this->db->field_exists('tampilkan', 'cbt_soal')) {
                    $this->db->where('tampilkan', '1');
                }
                if ($acakSoal) {
                    $this->db->order_by('RAND()');
                } else {
                    $this->db->order_by('nomor_soal', 'ASC');
                }
                $this->db->limit($limit);
                $rows = $this->db->get('cbt_soal')->result();
                foreach ($rows as $r) {
                    $selectedSoals[] = $r;
                }
            }

            $nomorAlias = 1;
            foreach ($selectedSoals as $s) {
                $opsiList = ['A', 'B', 'C', 'D'];
                if (!empty($s->opsi_e)) {
                    $opsiList[] = 'E';
                }
                if ($acakOpsi && (int) ($s->jenis ?? 1) === 1) {
                    shuffle($opsiList);
                }

                $insertSoalSiswa = [
                    'id_bank'       => $idBank,
                    'id_jadwal'     => $idJadwal,
                    'id_siswa'      => $idSiswa,
                    'id_soal'       => $s->id_soal,
                    'jenis_soal'    => $s->jenis ?? 1,
                    'no_soal_alias' => $nomorAlias,
                    'opsi_alias_a'  => $opsiList[0] ?? 'A',
                    'opsi_alias_b'  => $opsiList[1] ?? 'B',
                    'opsi_alias_c'  => $opsiList[2] ?? 'C',
                    'opsi_alias_d'  => $opsiList[3] ?? 'D',
                    'opsi_alias_e'  => $opsiList[4] ?? '',
                    'jawaban_alias' => '',
                    'jawaban_siswa' => '',
                    'jawaban_benar' => $s->jawaban ?? '',
                    'point_essai'   => 0,
                    'soal_end'      => ($nomorAlias === count($selectedSoals)) ? 1 : 0
                ];
                if ($this->db->field_exists('ragu', 'cbt_soal_siswa')) {
                    $insertSoalSiswa['ragu'] = 0;
                }

                $this->db->insert('cbt_soal_siswa', $insertSoalSiswa);
                $nomorAlias++;
            }

            $existingRows = $this->db
                ->where(['id_jadwal' => $idJadwal, 'id_siswa' => $idSiswa])
                ->order_by('no_soal_alias', 'ASC')
                ->get('cbt_soal_siswa')
                ->result();
        }

        // Gabungkan dengan konten soal dari cbt_soal
        $soalIds = array_map(function ($r) { return (int) $r->id_soal; }, $existingRows);
        $soalBankMap = [];
        if (!empty($soalIds)) {
            $bankRows = $this->db->where_in('id_soal', $soalIds)->get('cbt_soal')->result();
            foreach ($bankRows as $br) {
                $soalBankMap[(int) $br->id_soal] = $br;
            }
        }

        $formatted = [];
        foreach ($existingRows as $row) {
            $masterSoal = $soalBankMap[(int) $row->id_soal] ?? null;
            if (!$masterSoal) {
                continue;
            }

            $jenis = (int) ($row->jenis_soal ?? $masterSoal->jenis ?? 1);
            $options = [];

            if ($jenis === 1) {
                // Pilihan Ganda (mapping alias A-E ke opsi asli agar acak opsi kompatibel dengan web)
                $aliasMap = [
                    'A' => $row->opsi_alias_a ?: 'A',
                    'B' => $row->opsi_alias_b ?: 'B',
                    'C' => $row->opsi_alias_c ?: 'C',
                    'D' => $row->opsi_alias_d ?: 'D',
                    'E' => $row->opsi_alias_e ?: 'E'
                ];
                foreach ($aliasMap as $tampilKey => $asalKey) {
                    $colName = 'opsi_' . strtolower($asalKey);
                    $opsiHtml = $masterSoal->$colName ?? '';
                    if (trim(strip_tags((string) $opsiHtml)) !== '' || strpos((string) $opsiHtml, '<img') !== false) {
                        $options[] = [
                            'key'      => $asalKey,
                            'label'    => $tampilKey,
                            'text_html'=> $this->normalizeHtmlMediaUrls($opsiHtml)
                        ];
                    }
                }
            } elseif ($jenis === 2) {
                // Pilihan Ganda Kompleks
                $opsiKompleks = @unserialize((string) ($masterSoal->opsi_a ?? ''));
                if (!is_array($opsiKompleks)) {
                    $opsiKompleks = json_decode((string) ($masterSoal->opsi_a ?? ''), true);
                }
                if (is_array($opsiKompleks)) {
                    foreach ($opsiKompleks as $kKey => $kVal) {
                        $options[] = [
                            'key'       => (string) $kKey,
                            'label'     => (string) $kKey,
                            'text_html' => $this->normalizeHtmlMediaUrls((string) $kVal)
                        ];
                    }
                }
            }

            $formatted[] = [
                'no'            => (int) $row->no_soal_alias,
                'id_soal'       => (int) $row->id_soal,
                'jenis'         => $jenis,
                'question_html' => $this->normalizeHtmlMediaUrls($masterSoal->soal ?? ''),
                'options'       => $options,
                'saved_answer'  => (string) ($row->jawaban_siswa ?? ''),
                'is_ragu'       => ((int) ($row->ragu ?? 0) === 1)
            ];
        }

        return $formatted;
    }

    private function finalizeExamSubmission($idSiswa, $idJadwal)
    {
        $nowStr = date('Y-m-d H:i:s');
        $jadwal = $this->getJadwalDetailRow($idJadwal);
        $soalRows = $this->db->table_exists('cbt_soal_siswa')
            ? $this->db->get_where('cbt_soal_siswa', ['id_jadwal' => $idJadwal, 'id_siswa' => $idSiswa])->result()
            : [];

        $totalSoal   = count($soalRows);
        $terjawab    = 0;
        $pgTotal     = 0;
        $pgBenar     = 0;

        foreach ($soalRows as $sr) {
            $jwb = trim((string) ($sr->jawaban_siswa ?? ''));
            if ($jwb !== '') {
                $terjawab++;
            }
            if ((int) ($sr->jenis_soal ?? 1) === 1) {
                $pgTotal++;
                if ($jwb !== '' && strtoupper($jwb) === strtoupper(trim((string) ($sr->jawaban_benar ?? '')))) {
                    $pgBenar++;
                }
            }
        }

        $bobotPg = (float) ($jadwal->bobot_pg ?? 100);
        $skorPg  = ($pgTotal > 0) ? round(($pgBenar / $pgTotal) * $bobotPg, 2) : 0;

        // Perbarui cbt_durasi_siswa menjadi selesai (status = 2)
        $durasi = $this->db->get_where('cbt_durasi_siswa', [
            'id_jadwal' => $idJadwal,
            'id_siswa'  => $idSiswa
        ])->row();

        if ($durasi) {
            $startTs    = !empty($durasi->mulai) ? strtotime($durasi->mulai) : time();
            $elapsedSec = max(0, time() - $startTs);
            $updateDurasi = [
                'status'  => '2',
                'selesai' => $nowStr
            ];
            if ($this->db->field_exists('lama_ujian', 'cbt_durasi_siswa')) {
                $updateDurasi['lama_ujian'] = gmdate('H:i:s', $elapsedSec);
            }
            $this->db->where('id_durasi', $durasi->id_durasi)->update('cbt_durasi_siswa', $updateDurasi);
        }

        // Simpan rekap nilai otomatis ke cbt_nilai jika tabel tersedia
        if ($this->db->table_exists('cbt_nilai')) {
            $nilaiRow = $this->db->get_where('cbt_nilai', [
                'id_jadwal' => $idJadwal,
                'id_siswa'  => $idSiswa
            ])->row();

            $nilaiData = [
                'id_jadwal' => $idJadwal,
                'id_siswa'  => $idSiswa,
                'pg_benar'  => $pgBenar,
                'pg_nilai'  => $skorPg
            ];
            if ($this->db->field_exists('status', 'cbt_nilai')) {
                $nilaiData['status'] = 1;
            }

            if ($nilaiRow) {
                $this->db->where('id_nilai', $nilaiRow->id_nilai)->update('cbt_nilai', $nilaiData);
            } else {
                $this->db->insert('cbt_nilai', $nilaiData);
            }
        }

        $tampilNilai = ((string) ($jadwal->hasil_tampil ?? '0') === '1');

        return [
            'id_jadwal'     => $idJadwal,
            'status'        => 'FINISHED',
            'finished_at'   => $nowStr,
            'total_soal'    => $totalSoal,
            'terjawab'      => $terjawab,
            'kosong'        => max(0, $totalSoal - $terjawab),
            'tampil_nilai'  => $tampilNilai,
            'pg_benar'      => $tampilNilai ? $pgBenar : null,
            'skor_sementara'=> $tampilNilai ? $skorPg : null
        ];
    }

    // =========================================================================
    // HELPER: SUSUN PROFIL LENGKAP SISWA (KELAS, NO PESERTA, RUANG & SESI)
    // =========================================================================
    private function buildSiswaProfileData($siswa, $tpSmt)
    {
        $idKelas = 0;
        $namaKelas = '-';
        $levelKelas = null;

        if ($this->db->table_exists('kelas_siswa')) {
            $kelasCol = $this->db->field_exists('id_kelas', 'kelas_siswa') ? 'id_kelas' : 'kelas_id';
            $siswaCol = $this->db->field_exists('id_siswa', 'kelas_siswa') ? 'id_siswa' : 'siswa_id';

            $selectK = 'ks.' . $kelasCol . ' AS kelas_val, k.nama_kelas';
            if ($this->db->table_exists('master_kelas') && $this->db->field_exists('level_id', 'master_kelas')) {
                $selectK .= ', k.level_id';
            }

            $this->db->select($selectK);
            $this->db->from('kelas_siswa ks');
            $this->db->join('master_kelas k', 'k.id_kelas = ks.' . $kelasCol, 'left');
            $this->db->where('ks.' . $siswaCol, $siswa->id_siswa);
            if ($tpSmt['id_tp'] > 0 && $this->db->field_exists('id_tp', 'kelas_siswa')) {
                $this->db->where('ks.id_tp', $tpSmt['id_tp']);
            }
            if ($tpSmt['id_smt'] > 0 && $this->db->field_exists('id_smt', 'kelas_siswa')) {
                $this->db->where('ks.id_smt', $tpSmt['id_smt']);
            }
            $kRow = $this->db->get()->row();

            if (!$kRow) {
                $this->db->select($selectK);
                $this->db->from('kelas_siswa ks');
                $this->db->join('master_kelas k', 'k.id_kelas = ks.' . $kelasCol, 'left');
                $this->db->where('ks.' . $siswaCol, $siswa->id_siswa);
                $kRow = $this->db->get()->row();
            }

            if ($kRow) {
                $idKelas    = (int) ($kRow->kelas_val ?? 0);
                $namaKelas  = $kRow->nama_kelas ?? '-';
                $levelKelas = $kRow->level_id ?? null;
            }
        }

        if ($idKelas <= 0) {
            $rawKelasSiswa = $siswa->id_kelas ?? ($siswa->kelas_id ?? 0);
            if ((int) $rawKelasSiswa > 0) {
                $kRow = $this->db->get_where('master_kelas', ['id_kelas' => (int) $rawKelasSiswa])->row();
                if ($kRow) {
                    $idKelas    = (int) $kRow->id_kelas;
                    $namaKelas  = $kRow->nama_kelas ?? '-';
                    $levelKelas = $kRow->level_id ?? null;
                }
            }
        }

        $nomorPeserta = '-';
        if ($this->db->table_exists('cbt_nomor_peserta')) {
            $this->db->where('id_siswa', $siswa->id_siswa);
            if ($tpSmt['id_tp'] > 0 && $this->db->field_exists('id_tp', 'cbt_nomor_peserta')) {
                $this->db->where('id_tp', $tpSmt['id_tp']);
            }
            $npRow = $this->db->get('cbt_nomor_peserta')->row();
            if (!$npRow) {
                $npRow = $this->db->get_where('cbt_nomor_peserta', ['id_siswa' => $siswa->id_siswa])->row();
            }
            if ($npRow && !empty($npRow->nomor_peserta)) {
                $nomorPeserta = $npRow->nomor_peserta;
            }
        }

        $idRuang = 0;
        $namaRuang = '-';
        $idSesi = 0;
        $namaSesi = '-';
        $sesiMulai = '00:00:00';
        $sesiAkhir = '23:59:59';

        if ($this->db->table_exists('cbt_sesi_siswa')) {
            $this->db->select('ss.ruang_id, ss.sesi_id, r.nama_ruang, se.nama_sesi, se.waktu_mulai, se.waktu_akhir');
            $this->db->from('cbt_sesi_siswa ss');
            $this->db->join('cbt_ruang r', 'r.id_ruang = ss.ruang_id', 'left');
            $this->db->join('cbt_sesi se', 'se.id_sesi = ss.sesi_id', 'left');
            $this->db->where('ss.siswa_id', $siswa->id_siswa);
            if ($tpSmt['id_tp'] > 0 && $this->db->field_exists('tp_id', 'cbt_sesi_siswa')) {
                $this->db->where('ss.tp_id', $tpSmt['id_tp']);
            }
            if ($tpSmt['id_smt'] > 0 && $this->db->field_exists('smt_id', 'cbt_sesi_siswa')) {
                $this->db->where('ss.smt_id', $tpSmt['id_smt']);
            }
            $ssRow = $this->db->get()->row();

            if (!$ssRow) {
                $this->db->select('ss.ruang_id, ss.sesi_id, r.nama_ruang, se.nama_sesi, se.waktu_mulai, se.waktu_akhir');
                $this->db->from('cbt_sesi_siswa ss');
                $this->db->join('cbt_ruang r', 'r.id_ruang = ss.ruang_id', 'left');
                $this->db->join('cbt_sesi se', 'se.id_sesi = ss.sesi_id', 'left');
                $this->db->where('ss.siswa_id', $siswa->id_siswa);
                $ssRow = $this->db->get()->row();
            }

            if ($ssRow) {
                $idRuang   = (int) ($ssRow->ruang_id ?? 0);
                $namaRuang = $ssRow->nama_ruang ?? '-';
                $idSesi    = (int) ($ssRow->sesi_id ?? 0);
                $namaSesi  = $ssRow->nama_sesi ?? '-';
                $sesiMulai = $ssRow->waktu_mulai ?? '00:00:00';
                $sesiAkhir = $ssRow->waktu_akhir ?? '23:59:59';
            }
        }

        return [
            'id_siswa'      => (int) $siswa->id_siswa,
            'nis'           => $siswa->nis ?? '-',
            'username'      => $siswa->username ?? '-',
            'nomor_peserta' => $nomorPeserta,
            'nama'          => $siswa->nama ?? 'Peserta',
            'foto'          => $this->resolveFotoUrl($siswa->foto ?? ''),
            'id_kelas'      => $idKelas,
            'nama_kelas'    => $namaKelas,
            'level_kelas'   => $levelKelas,
            'id_ruang'      => $idRuang,
            'nama_ruang'    => $namaRuang,
            'id_sesi'       => $idSesi,
            'nama_sesi'     => $namaSesi,
            'sesi_mulai'    => $sesiMulai,
            'sesi_akhir'    => $sesiAkhir
        ];
    }
}
