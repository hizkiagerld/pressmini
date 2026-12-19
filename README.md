# PressMini PDF

Prototipe aplikasi macOS untuk menyiapkan satu PDF agar ukurannya **di bawah 1 MB**. Aplikasi memproses berkas di Mac dan menyimpan hasil sebagai salinan.

## Mencoba aplikasi

1. Buka `build/PressMini PDF.app` dari Finder.
2. Klik **Pilih PDF…** atau seret satu PDF ke jendela aplikasi.
3. Klik **Kompres**.
4. Jika hasil belum di bawah batas, pilih **Coba kompresi gambar…** jika kualitas yang lebih rendah bisa diterima.
5. Jika hasil sesuai batas, klik **Simpan salinan…**.
6. Buka salinan di Preview untuk memeriksa keterbacaan sebelum mengunggahnya.

Mode gambar bisa membuat teks kecil kurang tajam. Teks pada salinan menjadi bagian dari gambar, dan tautan kehilangan fungsi klik.

## Cara kerjanya

1. Aplikasi memeriksa ukuran PDF. Berkas yang sudah di bawah 1.000.000 byte bisa langsung dipakai.
2. Jika ukurannya masih mencapai batas, aplikasi mencoba mengoptimalkan PDF sambil mempertahankan teks yang bisa dicari.
3. Jika pengguna menyetujui mode gambar, aplikasi mencoba beberapa tingkat ketajaman gambar dan memeriksa ukuran hasil tiap percobaan.
4. Aplikasi menawarkan penyimpanan jika PDF bisa dibuka kembali, jumlah halaman sama, dan ukurannya di bawah 1.000.000 byte.

Dalam uji lewat aplikasi, portofolio buatan lima halaman turun dari **8.121.935 byte** menjadi **497.092 byte** dengan mode gambar. Hasil untuk PDF lain bergantung pada jumlah halaman dan isinya.

## Menjalankan build

Siapkan macOS 14 atau lebih baru dan Xcode Command Line Tools. Buka Terminal di folder proyek ini.

```bash
bash build-app.sh
open "build/PressMini PDF.app"
```

Antarmuka memakai SwiftUI. Mesin kompresi memakai PDFKit, Core Graphics, dan Image I/O.
