# MemoApp (마크다운 스티커 메모앱)

바탕화면에 포스트잇처럼 메모를 띄워 두고, 모든 메모를 지정 폴더 안의 **마크다운(`.md`) 파일 한 개씩**으로 저장하는 오픈소스 데스크톱 메모 앱입니다.

- **Windows** (`app/`): .NET 10 WPF 네이티브 앱
- **macOS** (`mac/`): Swift 5.9 / AppKit 네이티브 패키지
- **공통 규격** (`spec/`): YAML front matter + `.md` 본문, `.설정.json`, `.휴지통/` 구조를 공유해 Google Drive·Dropbox·iCloud 등으로 동기화할 수 있습니다.

## 주요 기능

- **파일 기반 저장**: 메모 1장 = `.md` 파일 1개. 외부 에디터나 CLI 도구가 파일을 수정하면 메모 창에 바로 반영됩니다.
- **스티커 메모 창**: 8가지 색상, 제목줄 드래그 이동, 더블클릭 접기(190×26 고정 폭)·화면 상단 끝 탭(`<<제목>>`), 항상 위에 고정 / 바탕화면에 고정, 좌표 고정, `- [ ]` 체크박스 클릭 토글, `Ctrl/Cmd+클릭` 링크 열기.
- **사이드바**: 화면 좌우 끝 손잡이 탭, 자동 숨기기, 실시간 제목/본문 검색, 폴더 탭 및 순서 변경, 다중 선택 일괄 처리, 휴지통 복원.
- **전역 단축키 & 트레이**: 기본 단축키(`Alt+F1` / `Option+F1`)로 다른 앱 사용 중에도 즉시 새 메모 생성.

## 다운로드 및 실행

### Windows
1. [Releases](../../releases)에서 `MemoApp-win-x64.zip`을 내려받아 압축을 푼 뒤 `MemoApp.exe`를 실행합니다.
2. 또는 소스에서 직접 빌드할 수 있습니다(.NET 10 SDK 필요).
   ```powershell
   cd app
   dotnet build -c Release
   .\bin\Release\net10.0-windows\MemoApp.exe
   ```
- 기본 저장 폴더는 `문서\메모`이며, 사이드바의 **설정**에서 원하는 폴더로 변경할 수 있습니다.
- 상세 사용법은 [app/README.md](app/README.md)를 참고하세요.

### macOS
- macOS 13 (Ventura) 이상에서 직접 빌드해 실행할 수 있습니다.
  ```bash
  cd mac
  swift test
  swift build -c release
  .build/release/MemoApp
  ```
- 상세 안내는 [mac/README.md](mac/README.md)를 참고하세요.

## 라이선스

[MIT License](LICENSE)
