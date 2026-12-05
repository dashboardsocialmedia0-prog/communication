# Subha — AI Voice Communication Practice App

Production-ready full-stack mobile application built with **Flutter (Dart)**, **NestJS (TypeScript)**, **PostgreSQL + Prisma**, **Redis**, **BullMQ**, and **Firebase Cloud Messaging**.

---

## Folder Structure

```text
.
├── docker-compose.yml              # PostgreSQL 16 + Redis 7
├── backend/
│   ├── .env.example                # Validated at boot via Zod schema
│   ├── prisma/
│   │   ├── schema.prisma           # Full relational schema
│   │   └── seed.ts                 # Real geo reference dataset + customer scenarios
│   ├── src/
│   │   ├── auth/                   # Register, login, refresh rotation, forgot/reset, logout, WS ticket
│   │   ├── users/                  # Profile, consent, timezone, export/delete data
│   │   ├── geo/                    # GET /geo/countries, /states, /districts
│   │   ├── scenarios/              # Customer practice scenarios
│   │   ├── sessions/               # Server-authoritative 1-hour usage metering & session lifecycle
│   │   ├── voice-gateway/          # WebSocket gateway, provider-agnostic STT/LLM/TTS, emotion engine
│   │   ├── analysis/               # BullMQ async character analysis processor (Zod-validated rubric)
│   │   ├── reports/                # Past reports & detailed coaching reports
│   │   ├── streaks/                # Snapchat-style timezone-aware streak system
│   │   ├── leaderboard/            # Redis sorted-set leaderboard with deterministic tie-breaks
│   │   └── notifications/          # FCM token registry, preferences, deduped push delivery
│   └── test/                       # E2E auth integration test
└── mobile/
    ├── pubspec.yaml
    └── lib/
        ├── core/
        │   ├── config/             # API/WS base URLs
        │   ├── network/            # Dio client with single-flight 401 refresh + secure token storage
        │   ├── router/             # go_router auth guard + 2-tab StatefulShellRoute
        │   ├── theme/              # Stitch monochrome Dark & White design tokens & ThemeData
        │   └── widgets/            # AppButton, AppTextField, AppCard, StreakBadge, StateViews
        └── features/
            ├── auth/               # Splash bootstrap, Login, Create Account, Forgot Password
            ├── shell/              # Bottom navigation (Home, Profile)
            ├── call/               # Home dashboard & full-duplex AI Voice Call screen
            ├── reports/            # Conversation report detail
            ├── streaks/            # Streak summary & month calendar
            ├── leaderboard/        # Top 3 podium + paginated list + pinned rank
            └── profile/            # User profile, own streak, View All Streaks, Sign Out
```

---

## WebSocket Event Contract (`/ws/voice`)

Authenticate via query param `?ticket=<ws-ticket>` (from `POST /api/v1/auth/ws-ticket`) or `Authorization: Bearer <accessToken>`.

### Client -> Server
- **Binary frame**: Raw PCM16, 16 kHz, mono, 20 ms audio frames.
- `{"type":"session.start","sessionId":"<uuid>"}` — Attach socket to active call session.
- `{"type":"session.heartbeat"}` — Sent every 5 s for server-authoritative usage metering.
- `{"type":"user.turn.end"}` — Signals end-of-turn for STT -> LLM -> TTS pipeline.
- `{"type":"barge_in"}` — Immediately aborts active AI TTS playback.
- `{"type":"auth.refresh","accessToken":"<jwt>"}` — Re-authenticates socket without dropping the call.
- `{"type":"session.end"}` — Ends session cleanly and triggers post-call analysis.

### Server -> Client
- **Binary frame**: Streamed PCM16 16 kHz TTS audio chunks.
- `{"type":"session.ready","sessionId":"<uuid>","emotion":"ANGRY","scenarioTitle":"..."}`
- `{"type":"stt.final","text":"...","language":"en"}`
- `{"type":"ai.emotion","emotion":"FRUSTRATED"}`
- `{"type":"ai.text.delta","delta":"..."}`
- `{"type":"ai.barge_in_ack"}`
- `{"type":"ai.turn.end"}`
- `{"type":"usage.warning","remainingSeconds":300,"message":"..."}` (at 55 min)
- `{"type":"usage.limit_reached","remainingSeconds":0,"message":"..."}` (at 60 min)
- `{"type":"language.unsupported","message":"..."}`
- `{"type":"error","code":"...","message":"..."}`

---

## Setup & Run Instructions

### 1. Start PostgreSQL & Redis
```bash
docker compose up -d
```

### 2. Configure & Run Backend
```bash
cd backend
cp .env.example .env
# Fill in API keys (Deepgram/Google STT, OpenAI/Gemini LLM, ElevenLabs/Google TTS, Firebase)
npm install
npx prisma migrate dev --name init
npm run prisma:seed
npm run start:dev
```
- Swagger / OpenAPI docs: `http://localhost:3000/api/docs`
- Run unit tests: `npm test`
- Run auth E2E test: `npm run test:e2e`

### 3. Run Flutter Mobile App (Android & iOS)
```bash
cd mobile
flutter pub get
# Android emulator (default points to 10.0.2.2:3000)
flutter run
# iOS simulator
flutter run --dart-define=API_BASE_URL=http://localhost:3000/api/v1 --dart-define=WS_BASE_URL=ws://localhost:3000/ws/voice
```
- **Android**: Add `RECORD_AUDIO`, `FOREGROUND_SERVICE_MICROPHONE`, and `POST_NOTIFICATIONS` permissions in `android/app/src/main/AndroidManifest.xml`.
- **iOS**: Add `NSMicrophoneUsageDescription` and `UIBackgroundModes` (`audio`, `remote-notification`) in `ios/Runner/Info.plist`.
