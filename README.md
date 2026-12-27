# Meson eMMC Boot Fix

Script Bash cho TV box Amlogic chạy Armbian từ eMMC. Script thử khắc phục tình trạng box không lên sau khi reboot bằng cách giữ initramfs và device tree (DTB) tại vị trí U-Boot đã nạp trong RAM.

## Thiết bị và mức kiểm chứng

| Thiết bị | DTB gốc | Kết quả |
| --- | --- | --- |
| A95X F3 Air (S905X3) | `meson-sm1-a95xf3-air.dtb` | Cấu hình thử đã boot thành công một lần từ eMMC, không cắm USB. Độ ổn định dài hạn chưa được xác nhận. |
| S905W/P281 | `meson-gxl-s905w-p281.dtb` | Đã đối chiếu bộ file boot trên USB. Chưa thử boot trên box thật. |

Script kiểm tra model qua `/proc/device-tree/compatible` và so sánh SHA-256 của kernel, initramfs, DTB, U-Boot, `emmc_autoscript` và cấu hình extlinux gốc. Hai box cùng model có thể dùng bộ file khác nhau. Nếu kiểm tra thất bại, dừng lại và giữ nguyên cấu hình boot.

## Tải và kiểm tra trên box

Chạy trong phiên SSH của Armbian. Nếu đã clone repo, chuyển vào thư mục repo và bỏ qua bước tải.

```sh
curl -fL -o meson-emmc-boot-fix.sh https://raw.githubusercontent.com/tienanhemho/meson-emmc-boot-fix/main/meson-emmc-boot-fix.sh
sudo bash meson-emmc-boot-fix.sh --check
```

`--check` chỉ đọc thông tin. Mặc định script kiểm tra `/boot` trên phân vùng FAT `BOOT_EMMC` và yêu cầu hệ thống đang chạy từ `ROOT_EMMC` trên cùng eMMC. Nếu bạn đang boot từ USB, xem phần cứu hộ bên dưới.

## Áp dụng và xác minh

Chuẩn bị USB Armbian có thể boot trên box và sao lưu `/boot` trước khi thay đổi. Chỉ tiếp tục khi `--check` báo `Boot profile matches`. Cần có `mkimage` để tạo script U-Boot. Nếu thiếu, cài bằng `sudo apt-get install u-boot-tools`.

```sh
sudo bash meson-emmc-boot-fix.sh --apply
```

Script đổi tên `extlinux/extlinux.conf` thành `extlinux/extlinux-stock.conf`, tạo cấu hình thử `extlinux/extlinux-emmc-nocopy.conf`, thêm 65.536 byte đệm vào **bản sao** DTB và tạo `boot.scr`. U-Boot sẽ thử cấu hình mới trước. Nếu lệnh boot trả quyền điều khiển về script, nó sẽ thử cấu hình gốc. Nếu box treo hoặc reset giữa chừng, dùng USB để khôi phục.

Khi script báo đã chuẩn bị xong, rút USB nếu đang chạy từ eMMC và chủ động chạy `sudo reboot`. Sau khi SSH vào lại, kiểm tra:

```sh
findmnt -no SOURCE /
sudo bash meson-emmc-boot-fix.sh --check
grep -oE '(a95x|p281)_boot\.test=nocopy' /proc/cmdline
```

Dấu `a95x_boot.test=nocopy` hoặc `p281_boot.test=nocopy` cho biết kernel đã nhận cấu hình thử. Nếu chỉ thấy file cấu hình đã tồn tại mà thiếu dấu này, chưa thể xác nhận lần boot đó đã dùng bản sửa.

## Khôi phục cấu hình gốc

Nếu box vẫn vào được Armbian từ eMMC, chạy lệnh sau rồi reboot:

```sh
sudo bash meson-emmc-boot-fix.sh --rollback
```

### Cứu hộ từ USB

Boot Armbian từ USB, tải script như trên và dùng `lsblk -o NAME,TYPE,FSTYPE,LABEL,MOUNTPOINTS` để xác định phân vùng `BOOT_EMMC`. Nếu phân vùng đã được mount, dùng đường dẫn hiện có thay cho `/mnt/emmc-boot`. Nếu chưa, chạy:

```sh
sudo mkdir -p /mnt/emmc-boot
sudo mount /dev/disk/by-label/BOOT_EMMC /mnt/emmc-boot
```

Khôi phục trên phân vùng eMMC đã mount:

```sh
sudo bash meson-emmc-boot-fix.sh --rollback /mnt/emmc-boot
```

Bạn cũng có thể dùng `--check /mnt/emmc-boot` và `--apply /mnt/emmc-boot` để kiểm tra và áp dụng từ USB sau khi đã cài Armbian lên eMMC. Khi chạy từ USB, dấu trong `/proc/cmdline` thuộc phiên hiện tại. Hãy kiểm tra lại sau khi boot từ eMMC.

Sau khi thao tác thành công, unmount phân vùng vừa mount, tắt box bằng `sudo poweroff`, rút USB rồi cấp nguồn lại. Lệnh `--rollback` khôi phục tên `extlinux.conf` để U-Boot ưu tiên cấu hình gốc.

## Tham khảo

Cách thử dựa trên báo cáo về lỗi di chuyển initramfs và DTB trên một box SM1 khác. [Báo cáo thử nghiệm USB](https://github.com/callmesoul/sm1-ac213-armbian-notes/blob/main/docs/usb-boot.md) · [Tài liệu biến môi trường của U-Boot](https://docs.u-boot.org/en/latest/usage/environment.html#list-of-environment-variables)
