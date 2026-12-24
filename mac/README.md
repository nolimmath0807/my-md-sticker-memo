# My MD Sticker Memo (macOS 버전)

Windows 버전(`app/`)과 동일한 `.md` YAML front matter · `.설정.json` · `.휴지통/` 규격을 공유하는 macOS 네이티브 메모앱입니다.

## 요구 사항

- macOS 13 (Ventura) 이상
- Xcode Command Line Tools (`xcode-select --install`) 또는 Xcode

## 빌드 및 실행 (Mac 터미널)

```bash
git clone https://github.com/nolimmath0807/my-md-sticker-memo.git
cd my-md-sticker-memo/mac

# 단위 테스트 실행
swift test

# Release 빌드 및 실행
swift build -c release
.build/release/MemoApp
```

## Google Drive 메모 폴더 연결

- 최초 실행 시 `~/Library/CloudStorage/GoogleDrive-*/내 드라이브/메모` 경로가 있으면 자동으로 연결됩니다.
- 다른 폴더를 쓰려면 메뉴 막대 아이콘 → **설정…** 또는 사이드바의 **설정**에서 원하는 폴더를 선택하세요.
- 전역 단축키 기본값은 `Option+F1`(새 메모)이며, 설정 창에서 변경할 수 있습니다.
