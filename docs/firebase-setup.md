# Integrasi Firebase Android Liverride

Proyek Firebase: `liveride-fluter`. Paket Android: `com.example.liverride`.
Data bisnis tetap di Supabase. Tidak menggunakan Firestore.

## Status implementasi

Pembaruan server 1 November 2026: tabel integrasi dan kedua Edge Function sudah
dipasang. RLS tabel baru terverifikasi aktif. ID proyek Firebase sudah disetel.
Email/Password, Phone, serta sertifikat Android dikonfirmasi oleh pengguna.
APK uji dengan FIREBASE_AUTH_ENABLED=true sudah berhasil dibuat. Kredensial FCM
dan secret webhook sudah terpasang di server; webhook database telah diaktifkan.
Pemeriksaan database -> Edge Function -> Google menghasilkan HTTP 200 tanpa
mengirim notifikasi. Pengujian akun/perangkat nyata masih diperlukan.

Migrasi 202611010001, 202611010002, dan 202611010003 sudah diterapkan langsung
melalui CLI pada proyek ini. Bagian instalasi di bawah adalah referensi, bukan
instruksi untuk menjalankan ulang migrasi yang sudah diterapkan.

SDK Firebase Android, login email, verifikasi email, reset password Firebase,
login OTP nomor HP, penghubung identitas server, token push, notifikasi foreground,
background, dan pembukaan daftar notifikasi telah disiapkan dalam kode.

Login Firebase kini aktif pada build normal setelah konfigurasi server dipasang.
Opsi nomor HP tetap ditampilkan meskipun inisialisasi Firebase belum siap; saat
dipilih aplikasi mencoba inisialisasi kembali dan memberi pesan jika gagal.
Revisi login tunggal menghapus tombol akun lama dan pilihan penyedia pada lupa
password. Fungsi server email-auth sudah dipasang dengan verify_jwt=true.
Permintaan sebelum login mengirim JWT anon publik proyek khusus untuk fungsi ini.
Lihat artifacts/unified_email_login_report.md untuk status pemasangan dan tes.
Flag FIREBASE_AUTH_ENABLED=false tetap tersedia untuk build khusus Supabase.

## 1. Firebase Console

1. Authentication > Get started > Sign-in method: aktifkan Email/Password.
2. Aktifkan Phone. Gunakan nomor pengujian dan kode tetap yang ditentukan di
   Firebase dahulu. SMS nyata membutuhkan paket Blaze dan tunduk pada kuota.
   Perubahan billing harus dipilih sendiri oleh pemilik akun.
3. Project settings > Your apps > Android: tambahkan sertifikat debug berikut.

   SHA-1: `63:DB:D1:92:0D:99:15:47:D9:35:9A:FF:52:26:62:1E:56:01:54:D5`

   SHA-256: `C1:AC:61:3C:F2:FA:39:98:FE:88:7D:7E:D5:44:A9:FA:B3:F6:96:1C:F8:3A:31:86:0F:C8:42:2E:36:E8:E6:64`

   Sertifikat release/Play App Signing perlu didaftarkan juga sebelum rilis.
4. Unduh ulang google-services.json setelah mengubah konfigurasi Android jika
   diminta console, kemudian tempatkan di android/app/google-services.json.

## 2. Supabase

Proyek yang digunakan aplikasi: `rrgcvikwuqsxrzengdou`.

Login CLI di terminal lokal (jangan mengirim token ke chat):

```powershell
npx supabase login
```

SQL baru tersedia di
`supabase/migrations/202611010001_firebase_integration.sql`.
Periksa terhadap schema proyek asli, lalu jalankan sekali melalui SQL Editor.
Migrasi menambah tabel firebase_identities, push_tokens, serta dua fungsi terbatas.
Tidak menghapus akun atau mengubah ID pengguna/data touring yang sudah ada.

Simpan secrets berikut langsung di Supabase Edge Function Secrets:

- FIREBASE_PROJECT_ID = liveride-fluter
- FIREBASE_SERVICE_ACCOUNT_JSON = isi kredensial service account pengirim FCM
- PUSH_WEBHOOK_SECRET = nilai acak kuat untuk autentikasi webhook

Service account perlu izin pengiriman Firebase Cloud Messaging pada proyek ini.
Private key server tidak boleh diletakkan di Flutter, google-services.json, APK,
repositori, atau chat. SUPABASE_SERVICE_ROLE_KEY disediakan runtime Supabase.

Deploy setelah akses CLI siap:

```powershell
npx supabase functions deploy firebase-auth-bridge --project-ref rrgcvikwuqsxrzengdou
npx supabase functions deploy send-push-notification --project-ref rrgcvikwuqsxrzengdou
```

Keduanya menggunakan verify_jwt=false karena bridge memverifikasi JWT Firebase
dan sender memverifikasi secret webhook sendiri. Jangan menghapus verifikasi
tersebut dari kode. Bridge memeriksa signature Google, issuer, audience, expiry,
serta verifikasi email sebelum mengakses akun lama.

Buat database webhook INSERT pada public.notifications:

- URL: https://rrgcvikwuqsxrzengdou.supabase.co/functions/v1/send-push-notification
- Method POST
- Header x-push-secret: nilai PUSH_WEBHOOK_SECRET
- Content-Type application/json

Webhook membaca ulang notifikasi berdasarkan ID dari database. Penerima dan isi
tidak diambil langsung dari nilai payload yang dikirim pemanggil.

Tambahkan `liverride://auth-callback` pada Authentication > URL Configuration >
Redirect URLs. Ini diperlukan agar lupa password Supabase lama kembali ke aplikasi.
Jika email tidak terkirim, cek konfigurasi SMTP, template, dan log pengiriman
Supabase; perbaikan kode tidak dapat mengubah konfigurasi email server.

## 3. Membangun APK

```powershell
flutter build apk --debug
```

Login Firebase aktif tanpa parameter tambahan. Untuk pengujian khusus akun lama,
gunakan --dart-define=FIREBASE_AUTH_ENABLED=false. Uji pemetaan UUID, OTP, dan reset
di perangkat sebelum rilis; kemunculan tombol tidak membuktikan SMS sudah diterima.

## Perilaku akun dan batas migrasi

- Email terverifikasi yang sama dipetakan ke UUID Supabase lama; password
  Supabase lama tidak diekspor atau disalin otomatis ke Firebase.
- Setelah fungsi email-auth dipasang, pengguna lama memakai tombol Masuk yang
  sama. Server hanya menerima password Supabase jika email belum ada di Firebase.
  Untuk beralih, daftar Firebase dengan email yang sama dan verifikasi email.
  Reset password memilih layanan di server tanpa mengungkap jenis akun.
- Akun nomor HP baru menggunakan identitas Supabase dengan email internal.
  Login HP dan email yang belum ditautkan di Firebase dapat menghasilkan dua akun.
  Penautan nomor ke akun email lama belum tersedia di UI; jangan menganggap
  keduanya otomatis satu akun.
- Bridge mempertahankan mekanisme sesi Supabase, bukan third-party JWT langsung.
  Menonaktifkan/reset akun Firebase tidak otomatis mencabut sesi Supabase yang
  sudah terbit. Sebelum penggunaan produksi, tentukan kebijakan pencabutan sesi
  lintas penyedia dan uji penonaktifan/reset pada seluruh perangkat.
- Pengiriman webhook dapat diulang dan dapat menimbulkan notifikasi ganda bila
  sebagian perangkat sudah terkirim sebelum kegagalan; belum ada antrean retry
  persisten atau catatan delivery per perangkat.
- Konfigurasi platform lain (iOS/Web) belum disiapkan.

## Pengujian langsung setelah konfigurasi

1. Email baru: daftar > verifikasi email > login > cek profil dan akses grup.
2. Email lama yang sama: cek UUID, peran, grup, dan riwayat tetap sama.
3. OTP nomor uji: kode salah, kode benar, kirim ulang, dan login ulang.
4. Lupa password Firebase dan Supabase lama: email sampai, ubah password,
   password lama ditolak, password baru diterima.
5. Notifikasi pada foreground, background, aplikasi tertutup, logout, dan ganti
   akun. Pastikan pesan akun lama tidak diterima akun yang baru.

Referensi:

- https://firebase.google.com/docs/auth/flutter/password-auth
- https://firebase.google.com/docs/auth/flutter/phone-auth
- https://firebase.google.com/docs/auth/limits
- https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages
- https://supabase.com/docs/reference/javascript/auth-admin-generatelink
