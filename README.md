<p align="center"><img src="icon.png" width="128" alt="popnote"></p>

# popnote

맥북 노치에 마우스를 올리고 누르면 내려오는 메모·체크리스트 앱. Swift 파일 하나(`CheckNote.swift`)로 되어 있다.

## 기능
- **노치에서 열기**: 노치(노치 없는 화면은 메뉴 막대 가운데)에 마우스를 올리면 살짝 커지고, 누르면 창이 내려온다. 마우스를 창 밖으로 빼면 접힌다. 📌 로 고정. 메뉴 막대 ☑︎ 나 ⌃⌥Space 로도 연다.
- **메모 = 글상자 하나**: 줄마다 모양을 고른다 — 제목 ⌘⌥1 · 글머리 ⌘⇧7 · 대시 ⌘⇧8 · 번호 ⌘⇧9 · 체크리스트 ⌘⇧L · 본문 ⌘⌥0. 줄 맨 앞에 `[] ` `# ` `* ` `- ` `1. ` 를 쳐도 바뀐다. 체크한 줄은 회색 + 취소선.
- 여러 줄 글자 단위 선택, ⌘/⌃ + A·C·X·V·Z.
- **작업 목록**(⌘O): 폴더별 메모, 남은 할 일 모아 보기, ⌘1~9 로 바꾸기.
- **두 손가락으로 옆으로 넘기기** = 다음·이전 메모.
- **첫 페이지 = 알람·타이머**: 5·10·25·50분 타이머, 요일 반복 알람. 울리면 노치 창이 내려오고 소리가 난다(끄기 / 5분 뒤).
- **주기 리마인더**: 남은 할 일이 있으면 15분~3시간마다 알림(밤 11시~아침 8시 쉼).
- **AI 사용량**(창 아래):
  - Claude 5시간·주간 사용률 — Claude Code 에 로그인돼 있으면 Keychain 의 로그인 정보로 읽는다.
  - Gemini 5시간·주간 한도 — Antigravity 앱이 켜져 있으면 그 앱의 로컬 서버에서 읽는다.
  - 둘 다 없으면 「못 읽음」.

## 설치
macOS 26 이상, Xcode Command Line Tools(`xcode-select --install`).

```sh
git clone https://github.com/gannabgreat/popnote.git
cd popnote
zsh build.sh            # ~/Applications/popnote.app 설치, 로그인 때 자동 실행
zsh build.sh --remove   # 제거(메모 파일은 남김)
```

## 데이터
- 메모는 `~/Library/Application Support/CheckNote/notes.json` 에만 저장된다(직전본 `.bak`). 밖으로 보내지 않는다.
- 사용량 요약 캐시와 로그는 `~/.local/state/macbook-bot/` 에 남는다. 계정 정보와 토큰은 파일에 쓰지 않는다.
- 네트워크로 나가는 요청:
  - Claude 사용량 조회(`api.anthropic.com`) 하나뿐이다.
  - Antigravity 조회는 내 맥 안(127.0.0.1)에서만 오간다.
