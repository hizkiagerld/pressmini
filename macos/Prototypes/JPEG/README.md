# Prototipe kompresi JPEG

Alat uji baris perintah ini memakai kompresor JPEG PressMini PDF. Hasil harus lebih kecil dari 1.000.000 byte.

## Kompilasi dan jalankan

Gunakan macOS 14 atau yang lebih baru dengan Xcode Command Line Tools. Jalankan perintah dari direktori utama repositori.

```bash
mkdir -p build/jpeg-prototype
xcrun --sdk macosx swiftc -swift-version 6 -O \
  -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path build/module-cache \
  macos/Sources/Models/CompressionFile.swift macos/Sources/Services/FileStorageService.swift \
  macos/Sources/Services/Compressors/JPEGCompressor.swift \
  macos/Prototypes/JPEG/compress.swift -o build/jpeg-prototype/compress-jpeg
```

Ganti `input.jpg` dengan lokasi JPEG sumber. Pilih nama keluaran baru jika `output.jpg` sudah ada.

```bash
build/jpeg-prototype/compress-jpeg input.jpg output.jpg
```

Jika JPEG sumber sudah di bawah batas, prototipe menampilkan ukurannya. Untuk sumber yang lebih besar, prototipe mencoba kualitas 0,95 hingga 0,72 pada setiap ukuran.

Jika hasil masih terlalu besar, prototipe mengurangi sisi terpanjang secara bertahap. Batas percobaan ini adalah 5.000 piksel pada awal kompresi dan 1.600 piksel saat memperkecil gambar. Gambar yang lebih kecil diproses pada ukuran aslinya.

## Ulangi uji keterbacaan

Skrip berikut membuat scan sintetis 300 dpi. Apple Vision memeriksa kecocokan tiga baris teks berukuran 8, 6, dan 5 pt sebelum dan sesudah kompresi.

```bash
xcrun --sdk macosx swiftc -swift-version 6 -O \
  -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path build/module-cache \
  macos/Prototypes/JPEG/check-scan.swift -o build/jpeg-prototype/check-scan

sample_dir=$(mktemp -d "$PWD/build/jpeg-prototype/scan-test.XXXXXX")
build/jpeg-prototype/check-scan make "$sample_dir/scan.jpeg"
build/jpeg-prototype/compress-jpeg "$sample_dir/scan.jpeg" "$sample_dir/scan-under-1mb.jpeg"
build/jpeg-prototype/check-scan check "$sample_dir/scan.jpeg" "$sample_dir/scan-under-1mb.jpeg"
```

## Pasfoto uji

Pasfoto sintetis dibuat dengan ImageGen bawaan. Sampel lokalnya disimpan di `Sample PDF & JPEG/jpeg-prototype/pasfoto.JPG`.

> Generate one photorealistic synthetic passport-style head-and-shoulders test portrait of a fictional adult. Straight-on framing, centered, neutral expression, even lighting, plain light gray background, dark collared shirt, portrait 3:4 aspect ratio. Include realistic fine hair, skin, and fabric texture for a JPEG compression benchmark. Use a high-resolution output if available. No text, borders, logos, documents, or watermarks.
