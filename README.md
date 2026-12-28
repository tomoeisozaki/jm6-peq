# JM6 PEQ

Equalizer 9 band untuk DAC USB-C **JCALLY JM6 Pro 2** di macOS. EQ dihitung oleh chip di dalam DAC, bukan oleh Mac.

![Tampilan JM6 PEQ](docs/screenshot.png)

**English:** Experimental 9-band hardware EQ controller for the JCALLY JM6 Pro 2 (firmware 9.5.2.5) on macOS 14+. Filters run in the DAC's own DSP and live in RAM only, so they are lost on unplug and the firmware is never modified. Build with `zsh build-jm6-app.sh`. Use at your own risk. The protocol is documented in [docs/PROTOCOL.md](docs/PROTOCOL.md).

## Baca dulu

- **Hanya untuk JM6 Pro 2 dengan firmware 9.5.2.5.** Aplikasi mengecek nama perangkat dan versi firmware, lalu menolak yang lain. JM6 Pro biasa belum pernah diuji.
- **Tidak mengubah firmware.** EQ disimpan di RAM DAC, jadi hilang saat DAC dicabut. Kalau hasilnya aneh, cabut lalu sambungkan lagi.
- **Mulai dari volume kecil.** Menaikkan slider membuat suara lebih keras dan bisa pecah.
- **Baru diuji di satu unit DAC.** Nilai EQ terbukti masuk dan terbaca balik dari DAC, tetapi efeknya ke suara belum diukur dengan alat.

## Penafian

Proyek ini **eksperimen** dan dibuat tanpa dokumentasi resmi dari vendor. Pembuat dan kontributor **tidak bertanggung jawab** atas kerusakan DAC, earphone, atau perangkat lain, gangguan pendengaran, kehilangan data, maupun hilangnya garansi. Dengan memakainya, kamu menerima risikonya sendiri.

## Yang dibutuhkan

- macOS 14 atau lebih baru
- Xcode Command Line Tools. Kalau belum ada, jalankan `xcode-select --install`

## Cara memasang

1. Unduh proyek ini (**Code > Download ZIP**) lalu ekstrak, atau pakai `git clone`.
2. Buka Terminal, ketik `cd ` lalu seret foldernya ke jendela Terminal, dan tekan Enter.
3. Buat aplikasinya:

   ```sh
   zsh build-jm6-app.sh
   ```

4. Buka aplikasinya:

   ```sh
   open "JM6 PEQ.app"
   ```

## Cara memakai

1. Sambungkan DAC, lalu buka aplikasi. Titik hijau berarti DAC terbaca.
2. Geser slider. EQ terkirim begitu slider dilepas.
3. Klik dua kali sebuah slider untuk kembali ke 0, atau klik **Flat semua** untuk mereset semuanya.
4. **Save preset** menyimpan pengaturan ke file. Setelah **Load preset**, klik **Apply ke DAC**.

Mode **Advanced** untuk mengatur jenis filter, frekuensi, gain, dan Q tiap band. Contoh preset ada di folder `presets`, dan dibuka lewat mode ini.

Kalau sample rate berubah, klik **Apply ke DAC** lagi supaya filternya dihitung ulang.

## Kalau bermasalah

| Masalah | Solusi |
|---|---|
| DAC tidak terbaca | Cabut, tunggu 5 detik, sambungkan lagi, lalu klik **Read DAC** |
| Muncul "Expected JM6PRO_2 firmware 9.5.2.5" | Versi DAC berbeda dan belum didukung. Jangan hapus pengecekannya |
| Suara pecah | Turunkan volume atau kurangi slider yang dinaikkan |
| Tidak bisa Apply di 352,8 atau 384 kHz | Filter sangat rendah tidak muat di presisi DAC. Pakai 192 kHz ke bawah |
| EQ hilang | Normal setelah DAC dicabut. Muat preset lalu Apply lagi |

## Rencana

Tujuan jangka panjangnya adalah tersedia di semua perangkat: DAC lain, versi firmware lain, serta Windows, Linux, dan Android. **Saat ini yang didukung baru JM6 Pro 2 di macOS**, dan belum ada jadwal untuk yang lain. Setiap DAC harus diuji dulu, jadi jangan mencoba aplikasi ini di perangkat yang belum didukung dengan mengubah kodenya.

## Melaporkan masalah

Buka **Issues** dan sertakan versi macOS, sample rate, versi firmware DAC, dan isi tombol **Log**. Jangan mengunggah file firmware.

## Untuk pengembang

Protokol EQ dijelaskan di [docs/PROTOCOL.md](docs/PROTOCOL.md). Alat baris perintah `jm6-peq` ikut dibuat saat build. Jalankan tanpa argumen untuk melihat perintahnya. Tes tanpa DAC:

```sh
"JM6 PEQ.app/Contents/MacOS/JM6 PEQ" --self-test
```

## Lisensi

[MIT](LICENSE). Proyek independen, tidak berafiliasi dengan JCALLY, Synaptics, Conexant, atau TTGK. Repo ini tidak berisi firmware vendor.
