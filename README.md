<div align="center">
  <img src="docs/assets/yobo.png" width="104" alt="Yobo 앱 아이콘">
  <h1>Yobo</h1>
  <p><strong>노치, 그 이상의 공간.</strong></p>
  <p>
    <a href="https://github.com/aodjo/Yobo/releases/latest"><img alt="최신 릴리스" src="https://img.shields.io/github/v/release/aodjo/Yobo?style=flat-square&amp;logo=github&amp;label=release&amp;labelColor=252530&amp;color=bdb5fa"></a>
    <img alt="macOS 14 이상" src="https://img.shields.io/badge/macOS-14%2B-bdb5fa?style=flat-square&amp;logo=apple&amp;logoColor=white&amp;labelColor=252530">
    <img alt="Apple Silicon 및 Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-bdb5fa?style=flat-square&amp;labelColor=252530">
    <a href="https://github.com/aodjo/homebrew-tap/blob/main/Casks/yobo.rb"><img alt="Homebrew Cask" src="https://img.shields.io/badge/Homebrew-Cask-f4cf88?style=flat-square&amp;logo=homebrew&amp;logoColor=white&amp;labelColor=252530"></a>
    <a href="LICENSE"><img alt="라이선스 MPL-2.0" src="https://img.shields.io/badge/license-MPL--2.0-bdb5fa?style=flat-square&amp;labelColor=252530"></a>
  </p>
  <p>
    <a href="https://github.com/aodjo/Yobo/releases/latest"><strong>Mac용 Yobo 다운로드</strong></a>
    &nbsp; · &nbsp; <a href="#설치">설치 방법</a>
    &nbsp; · &nbsp; <a href="https://github.com/aodjo/Yobo/issues">문제 신고</a>
  </p>
</div>

Mac에서 <kbd>⌘</kbd>를 **두 번** 누르면 화면 위쪽에 마지막으로 쓰던 도구가 펼쳐집니다. 자주 쓰는 폴더를 꺼내거나, 음악을 바꾸거나, 떠오른 생각을 바로 적어 보세요.

<p align="center">
  <img src="docs/assets/yobo.gif" width="840" alt="Yobo에 Design 폴더를 고정하고 하단 메뉴에서 음악과 빠른 메모로 전환하는 모습">
</p>

## 설치

**macOS 14 Sonoma 이상**에서 Apple Silicon과 Intel Mac을 모두 지원합니다.

### 직접 다운로드

[최신 릴리스](https://github.com/aodjo/Yobo/releases/latest)에서 `Yobo-…-universal.zip`을 내려받아 압축을 풀고, `Yobo.app`을 **응용 프로그램** 폴더로 옮겨 실행하세요. 

### Homebrew

```sh
brew tap aodjo/tap
brew trust --cask aodjo/tap/yobo
brew install --cask aodjo/tap/yobo
```

`brew trust`를 지원하지 않는 이전 버전에서는 두 번째 줄을 건너뛰세요. Homebrew로 설치한 앱은 `brew upgrade --cask aodjo/tap/yobo`로 업데이트할 수 있습니다.

## 처음 열었을 때

1. **열기** — <kbd>⌘</kbd>를 두 번 누르거나 화면 위쪽의 검은 영역을 클릭하세요.
2. **도구 전환** — 펼쳐진 패널 아래쪽에 포인터를 올리면 아이콘이 나타납니다. 맨 오른쪽 아이콘을 누르면 설정 창이 열립니다.
3. **권한 설정** — 다른 앱을 사용하는 중에 단축키가 동작하지 않으면 **설정 → 권한**에서 macOS 접근 권한을 확인하세요. 키를 두 번 누르는 간격은 **설정 → 일반**에서 조절할 수 있습니다.

## 노치에서 할 수 있는 일

| 도구 | 이렇게 써보세요 |
| --- | --- |
| **Dropfile** | Finder에서 파일이나 폴더를 끌어다 고정하세요. 원본은 제자리에 남습니다. |
| **음악** | Apple Music과 Spotify에서 곡을 넘기거나 재생을 멈추세요. 가사가 있는 곡은 재생 위치에 맞춰 가사가 움직입니다. |
| **빠른 메모** | 작업 중 떠오른 생각을 적어 두세요. 메모는 이 Mac에 자동으로 저장됩니다. |
| **집중 타이머** | 15분, 25분, 50분 중 하나를 선택하세요. 패널을 접어도 남은 시간이 보입니다. |
| **계산** | `48000/3`을 입력하면 바로 옆에 `16,000`이 표시됩니다. `3!`, `3^2`, `3**2`도 계산할 수 있습니다. |
| **환율** | `10 USD`를 입력하면 설정한 통화로 환산합니다. `10 USD to JPY`처럼 이번에 쓸 통화만 지정할 수도 있습니다. |
| **AI** | 질문을 입력하고 <kbd>Return</kbd>을 누르세요. 하단의 시계 모양 아이콘에서 이전 대화를 이어갈 수 있습니다. |

## AI로 도구 사용하기

**설정 → Agent**에서 사용할 서비스를 선택하세요. AI를 설정하기 전에도 파일 고정, 메모, 타이머, 계산을 사용할 수 있습니다.

| Agent | 준비할 것 |
| --- | --- |
| Codex · Claude | 이 Mac에 해당 CLI를 설치하고 로그인하세요. |
| OpenRouter | API 키를 등록하고 모델을 선택하세요. |
| API | OpenAI Chat Completions 호환 서버 주소와 모델 이름을 입력하세요. 인증이 필요한 서버는 API 키도 등록하세요. |

다음처럼 요청하면 Yobo가 필요한 도구를 선택합니다.

- “25분 집중 타이머 시작해 줘.”
- “내일 오후 4시부터 한 시간 동안 디자인 회의를 캘린더에 추가해 줘.”
- “Finder에서 선택한 파일 이름을 빠른 메모에 적어 줘.”

**설정 → 권한**에서 사용할 앱과 작업별 접근 범위를 정할 수 있습니다. 캘린더나 미리 알림 등은 macOS에서도 별도 허용이 필요할 수 있습니다.

<details>
<summary><strong>소스에서 빌드하기</strong></summary>

Swift 6 도구 체인이 포함된 Xcode가 필요합니다.

```sh
git clone https://github.com/aodjo/Yobo.git
cd Yobo
swift test
./scripts/build.sh
open build/Yobo.app
```

로컬 빌드 결과물은 `build/Yobo.app`에 생성됩니다. 별도 서명 설정이 없으면 빌드 스크립트가 임시 서명을 사용합니다.

</details>

## 라이선스

Yobo의 소스 코드는 [Mozilla Public License 2.0](LICENSE)으로 배포합니다. 상업적으로 사용할 수 있으며, MPL 적용 파일을 수정해 배포할 때는 해당 파일의 소스 코드를 받는 사람에게 같은 라이선스로 제공해야 합니다.

Yobo 이름과 로고에 대한 상표 사용권은 부여하지 않습니다. 앱 아이콘과 홍보용 이미지·영상은 소스 코드 라이선스 적용 대상에서 제외합니다.
