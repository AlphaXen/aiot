# AIoT

하나의 Flutter 프로젝트 안에 웹앱 두 개가 들어 있습니다.

| 앱 | 진입점 | 용도 | 배포 폴더 |
|---|---|---|---|
| **AIoT Home** | `lib/main_mobile.dart` | 스마트폰용 IoT 제어 웹앱 | `deploy/mobile` |
| **AIoT Console** | `lib/main_admin.dart` | PC용 관리자 대시보드 | `deploy/admin` |

## 구조

```
lib/
  shared/          두 앱이 같이 쓰는 모델과 상태 저장소 (HomeStore)
  mobile/          제어 앱: 즐겨찾기 · 기기 · 라이프 · 자동화 · 메뉴, 기기 상세 제어
  admin/           대시보드: 개요 · 기기 · 장소/방 · 자동화 · 멤버 · 활동 로그 · 펌웨어
  main_mobile.dart
  main_admin.dart
  main.dart        = 모바일 앱 (기본 실행용)
scripts/
  build_web.ps1    두 앱을 빌드해서 deploy/* 로 복사 (+ 선택적으로 Vercel 배포)
  vercel_build.sh  Git 연동 배포 시 Vercel 빌드 서버에서 실행
deploy/
  mobile/vercel.json
  admin/vercel.json
```

## 로컬 실행

```powershell
flutter run -d chrome -t lib/main_mobile.dart   # 모바일 앱 (F12 → 기기 모드로 보면 폰 화면)
flutter run -d chrome -t lib/main_admin.dart    # 관리자 대시보드
flutter test
```

## Vercel 배포 (프로젝트 2개)

### 방법 A — 로컬 빌드 후 업로드 (가장 간단)

```powershell
npm i -g vercel        # 처음 한 번
vercel login           # 처음 한 번

.\scripts\build_web.ps1                 # deploy/mobile, deploy/admin 생성
cd deploy\mobile; vercel --prod; cd ..\..   # 처음엔 새 프로젝트 이름 입력 (예: aiot-home)
cd deploy\admin;  vercel --prod; cd ..\..   # (예: aiot-console)
```

처음 한 번 연결하고 나면 `.\scripts\build_web.ps1 all -Deploy` 한 줄로 빌드와 배포가 같이 됩니다.

### 방법 B — GitHub 저장소 연동 (push하면 자동 배포)

같은 저장소를 Vercel에서 프로젝트 두 개로 import하고 각각 이렇게 설정합니다.

| 설정 | 모바일 프로젝트 | 관리자 프로젝트 |
|---|---|---|
| Framework Preset | Other | Other |
| Build Command | `bash scripts/vercel_build.sh mobile` | `bash scripts/vercel_build.sh admin` |
| Output Directory | `build/web_mobile` | `build/web_admin` |
| Install Command | `true` | `true` |

빌드할 때마다 Flutter SDK를 받기 때문에 첫 빌드는 몇 분 걸립니다.

## 데이터에 대해

사용자 앱 · 관리자 대시보드 · 센서룸 테스터(AlphaXen/aiot_server)는 모두 같은 서버
(`lib/shared/aiot_server.dart`의 `kAiotApi`, 기본 Railway)를 3초마다 읽고 씁니다.

| 관리자 대시보드 | 서버 | 반영되는 곳 |
|---|---|---|
| 식당 · 혼잡도: 인원 보정 | `set_count` 액션 | 사용자 앱 혼잡도 · 테스터 인원 |
| 메뉴 관리: 추가 · 수정 · 삭제 · 품절 | `PUT /api/admin/menus/:id` | 사용자 앱 식당 상세 '오늘의 메뉴' |
| IoT 센서: 환기 켜기 · 끄기, 환경 센서 값 고정 | `vent_on/off` · `sensor_set` | 테스터 화면 · 사용자 앱 '공부 공간' |
| AI 추천 설정 | `PUT /api/admin/ai` | 사용자 앱 '내 위치로 추천받기' |
| 대시보드 · 활동 로그 | `/api/events` | 테스터 입·퇴실 · 몰카, 사용자 앱 추천 · 몰카 수거 |
| 이용 통계 | `/api/stats` | 입실 기록 · 1분 단위 인원 기록 · AI 추천 기록 |

로컬 서버로 테스트: `flutter run -d chrome -t lib/main_admin.dart --dart-define=AIOT_API=http://localhost:3000`
