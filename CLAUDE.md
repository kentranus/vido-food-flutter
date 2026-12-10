# CLAUDE.md — VIDO Food: POS (Flutter)

App POS + Kiosk của **VIDO Food** (restaurant SaaS). Repo này là **public** — không ghi hạ tầng, tài khoản,
secret nào vào đây. Toàn bộ bối cảnh dự án, quy ước của chủ và playbook nằm ở repo **private**
`kentranus/vido-food-platform` (`CLAUDE.md`, `HANDOVER.md`, `docs/claude-memory/`) — đọc đó trước khi làm.

## Quy ước bắt buộc (tóm tắt)
- **Chỉ THÊM, không bỏ/đổi/redesign** màn, flow, nút, setting hiện có nếu chủ chưa duyệt. Stack cố định Flutter + Node.
- **Preview/screenshot trước, TestFlight/Release sau** — chờ chủ "duyệt/ok" rồi mới build release.
- Không commit `google-services.json`, `GoogleService-Info.plist`, keystore, `key.properties` (đều gitignored; CI
  nạp từ GitHub Secrets).
- Kiểm tra: `flutter analyze` sạch, `flutter test` pass trước khi push.

## Build
- **Cloud (cách chính)**: GitHub → Actions → "Release — VIDO Food: POS" → Run workflow (`platform`, `build_number`
  tăng dần). iOS tự lên TestFlight; Android ký release lên GitHub Release. Workflow: `.github/workflows/release.yml`.
- `build.yml` (cũ) vẫn build APK debug mỗi lần push `main` để sideload test nhanh.
- Local iOS: xem HANDOVER.md trong repo platform.

## Cấu trúc nhanh
`lib/pos/` (order_view, kiosk_screen, settings…), `lib/ui/` (theme/widgets port 1:1 từ React cũ), `lib/api.dart`
(gọi `api.vidofood.com`), `lib/pax.dart` + `android/.../MainActivity.kt` (PAX terminal qua MethodChannel `vido/pax`;
kết quả `simulated:true` KHÔNG được coi là approved), `lib/push.dart` (FCM project `vido-food`),
`lib/menu_sync.dart` (SSE menu sync).
