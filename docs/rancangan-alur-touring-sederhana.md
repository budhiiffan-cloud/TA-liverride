# Rancangan penyederhanaan alur touring Liverride

Tanggal: 30 Oktober 2026
Status: implementasi alur terbaru diterapkan pada 30 Oktober 2026.

## Keputusan yang sudah disepakati

- Ketika status touring RUNNING, sembunyikan tombol "Lihat Peta & Checkpoint"
  pada detail touring. Live Tracking menjadi akses utama untuk melihat peta,
  rute, dan checkpoint selama perjalanan.
- Sebelum touring dimulai, akses peta/checkpoint tetap tersedia.
- Keputusan ini menyembunyikan akses yang berulang; tidak menghapus data
  checkpoint, halaman peta, atau fitur pencatatan progres.
- Rancangan awal disimpan dahulu, kemudian pengguna meminta implementasinya.

## Alur sebelum perubahan

Ketua:
1. Buat touring melalui formulir informasi perjalanan.
2. Buka detail touring dan halaman susun rute/checkpoint.
3. Kelola persyaratan kesiapan dan peserta melalui akses masing-masing.
4. Periksa kesiapan peserta dan setujui persyaratan yang diperlukan.
5. Mulai touring setelah persyaratan wajib terpenuhi.
6. Akses Live Tracking, Ride Talk, chat, dan SOS dari akses yang tersedia.
7. Selesaikan touring; hasil tersedia melalui riwayat dan fitur terkait.

Anggota:
1. Bergabung dengan grup; grup privat memerlukan persetujuan.
2. Pilih touring dan gabung sesuai kuota; kuota penuh masuk waiting list.
3. Lengkapi checklist kesiapan melalui detail touring.
4. Saat touring berlangsung, buka Live Tracking.

## Alur terbaru yang diimplementasikan

Tiga tahap antarmuka: Persiapan → Perjalanan → Ringkasan.
Ini adalah pengelompokan antarmuka, bukan penambahan status database baru.

### Persiapan

- Satu alur pembuatan untuk informasi, rute, dan ringkasan touring.
- Pilih nama lokasi dan koordinat bersama; checkpoint tambahan opsional.
- Satu halaman touring mengelompokkan Rute, Peserta, dan Kesiapan.
- Template syarat dapat dipakai kembali dan disesuaikan oleh Panitia,
  sesuai hak akses yang sudah ada. Template disimpan per akun di perangkat.
- Tampilkan ringkasan kesiapan peserta dan akses langsung ke pemeriksaan.
- Tampilkan kekurangan wajib sebelum mulai beserta akses untuk melengkapinya.
- Tombol anggota mengikuti status: Gabung → Lengkapi Kesiapan.
- QR atau teks undangan dapat dipindai/ditempelkan pada Join Grup dan menuju
  touring setelah akses grup dipenuhi. Grup privat tetap menunggu persetujuan.
  Undangan ini bukan universal link yang otomatis membuka aplikasi dari browser.

### Perjalanan

- Ketua memulai touring secara manual setelah syarat wajib terpenuhi.
- Arahkan ke Live Tracking sebagai pusat perjalanan.
- Akses Ride Talk, anggota, chat, dan bantuan dari pusat perjalanan.
- Terapkan keputusan menyembunyikan tombol peta/checkpoint yang berulang.
- Tombol utama anggota menjadi Buka Perjalanan; ketua dapat menyelesaikan
  touring melalui kontrol khusus ketua.

### Ringkasan

- Setelah selesai, tampilkan ringkasan yang menghubungkan riwayat, statistik,
  foto, dan ekspor. Foto/ekspor tetap pilihan tambahan.
- Usulan: akses lihat rute/checkpoint tetap tersedia setelah selesai.
- Tombol setelah selesai bernama "Lihat Rute & Checkpoint".

## Aturan yang tetap dipertahankan

- Persetujuan anggota pada grup privat, otorisasi peran, kuota, waiting list,
  dan peninjauan kesiapan wajib.
- Ketua grup dan Leader touring tetap merupakan peran yang perlu dibedakan
  sesuai model aplikasi; penyederhanaan antarmuka tidak memberi izin baru.
- Touring batal merupakan cabang terpisah dari alur normal.
- Tidak otomatis menyetujui kesiapan, memulai/mengakhiri touring, atau
  menghapus syarat untuk mengurangi langkah.
- Belum ada perubahan aturan GPS, Geofencing, SOS, atau warna progres rute.

## Implementasi dan validasi

1. Akses peta yang berulang selama RUNNING sudah disembunyikan.
2. Detail OPEN menjadi Persiapan dengan pilihan Rute, Peserta, Kesiapan.
   Tindakan utama mengikuti status, keikutsertaan, dan peran.
3. Pembuatan touring menjadi Informasi → Rute → Ringkasan. Dua titik rute
   disimpan sebelum membuka Persiapan. Retry menyelesaikan record yang sama
   jika pembuatan record sudah berhasil tetapi langkah berikutnya gagal.
4. Checkpoint tambahan disisipkan sebelum tujuan dan urutan digeser otomatis.
   Pergeseran tidak memakai transaksi server; jika terputus, urutan dapat
   memiliki celah tetapi urutan relatif titik lama tetap terjaga.
5. Mulai memeriksa ulang peran Ketua, koordinat rute, satu Leader, dan kesiapan
   peserta. Tetap menggunakan status OPEN/RUNNING/COMPLETED/CANCELLED yang ada.
6. Sesudah Mulai, peserta terkonfirmasi langsung diarahkan ke Live Tracking.
   Menu perjalanan menambah anggota, checkpoint, dan chat. Ride Talk/SOS tetap.
7. Ketua menyelesaikan melalui menu touring dengan konfirmasi. Detail berubah
   menjadi Ringkasan dengan akses rute, foto, PDF dan progres checkpoint.
   Peserta yang membuka Live Tracking dari tab Peta juga diarahkan ke ringkasan
   baca-saja ketika touring berakhir, lalu daftar touring aktif dimuat ulang.
8. Tidak mengubah skema atau kebijakan database, dan tidak mengirim data
   touring percobaan ke server nyata. Pengujian memakai HTTP tiruan.

9. Halaman detail memeriksa perubahan status setiap 10 detik saat aplikasi aktif,
   sehingga anggota yang menunggu dapat melihat Buka Perjalanan tanpa refresh
   manual. Koneksi yang gagal sementara tidak menghapus halaman yang terbuka.

Seluruh 118 pengujian proyek lulus. Log: `artifacts/business_flow_all_tests.log`.
Pengujian workspace tambahan menyertakan pratinjau layout layar kecil; pratinjau
tersebut menggunakan font SDK pengujian, bukan rekaman dari HP.

Pemeriksaan kode pada seluruh bagian yang diubah tidak menemukan masalah.
APK debug final berhasil dibuat (`artifacts/business_flow_build.log`). Saat
pemeriksaan terakhir, tidak ada HP terhubung; verifikasi alur dengan perangkat
dan data touring nyata belum dilakukan. Semua mutasi dalam pengujian memakai
server tiruan, sehingga tidak membuat touring, peserta, atau notifikasi uji
di akun pengguna sebenarnya.
