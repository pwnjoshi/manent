# Manent — complete architecture

Written from the source on 30 November 2026 (branch `main`, commit `e13d9a4`).

> This document describes the code as it is now. [`architecture/roadmap-v2.md`](architecture/roadmap-v2.md) is the target plan, and section 12 notes where the code still differs from it.

---

## 1. What the app is

Manent is an iPhone app for meetings. It has no account and no server. It records a meeting, transcribes it in English and Hindi (including Hinglish), separates the speakers, writes formal Minutes of Meeting (MoM) with decisions and action items, and includes **Vidur**, an assistant that answers questions about your meetings. All of this runs on the phone. The only network use is a one-time download of about 1.9 GB of public model files from Hugging Face.

| Fact | Value |
|---|---|
| Platform | iOS 17+, iPhone only. Uses iOS 26 features (Liquid Glass, SpeechAnalyzer, continued-processing tasks) when the phone has them |
| UI / state | SwiftUI, Observation (`@Observable`), MVVM |
| Storage | SwiftData (8 entities) plus versioned JSON sidecar files in Application Support |
| Engine | Local Swift package `OfflineEngineKit`: WhisperKit, FluidAudio, llama.cpp |
| Size | ~53.5k lines in the app, ~18.3k in the engine, ~25.1k in tests. 313 source files, 2,685 functions |
| CI | GitHub Actions on macOS: Release build, engine and app tests, simulator smoke test, unsigned IPA. Sideloadly signs it on Windows |

---

## 2. Mindmap

```mermaid
mindmap
  root((Manent<br/>offline meeting app))
    App shell
      ManentApp + AppDelegate
      AppState sheets alerts tabs
      NavigationRouter deep links restore
      RootView MainTabView
        Meetings tab
        Actions tab
        Search tab
        Settings pushed from profile
      RecordingRecoveryCenter
      Deletion journal recovery
    Capture
      AudioRecordingService AVAudioEngine AAC
      RecordingChunkPump rolling chunks
      RollingAudioChunkWriter
      RecordingPreprocessingWorker
      RecordingTakeJournal crash safety
      Live captions
        SpeechAnalyzer iOS 26
        SFSpeechRecognizer fallback
        CaptionLanguageHub en-IN + hi-IN
        LanguageArbiter per phrase
        LiveCaptionStitcher
      Notes bookmarks photos
      Live Activity
    Offline engine OfflineEngineKit
      Models
        Whisper large-v3 turbo 629 MB
        FluidAudio diarizer 22 MB
        Qwen3 1.7B Q4 1.28 GB
        OfflineModelStore verify repair
        ResumableModelDownloader
        ModelMemoryAdmission
      MeetingAnalysisPipeline
        1 Transcription
          SpeechRegionPlanner
          SpeechLanguageResolver
          SpeechVocabulary priming
          RecordingReuse of live windows
          Caption disagreement retry
        2 Speakers
          Diarization + embeddings
          VoiceMatcher VoiceProfile
        3 Analysis minutes
          PromptNormalizer Hinglish
          LocalLanguageModel GBNF JSON
          TaskFinding TaskGrounding
          HindiMeetingExtractor rules
          MeetingAnalysisReducer
          MinutesBuilder Composer
          PartialAnalysisSalvage
        Checkpoints resumable
      ComputeEnvironment GPU vs CPU
    Orchestration
      AnalysisCoordinator
      AnalysisJobStore leases
      ProcessingPipelineViewModel
      ContinuedAnalysisRun
      OfflineAnalysisBackgroundScheduler
      Local notifications
    Meeting record
      Lifecycle state machine
      Speaker review naming
      Transcript edit and audio
      Minutes Actions Decisions
      Review checklist finalize
      MoM document PDF signature
      Minutes Studio templates letterhead
      Share export record
    Vidur assistant
      Small talk and commands
      QuickAnswerer instant tiers
      RAG index retriever prompt
      Qwen3 streamed cited answers
      Answer guard and hygiene
      Hindi cross-script search
      Series comparison approvals
    Planning and tasks
      Schedule meeting templates
      Recurrence series follow-up
      Agenda prep
      Apple Calendar
      Actions console
      Reminders sync
      Task responses
    Data and privacy
      SwiftData 8 entities
      JSON sidecars atomic protected
      DeletionCoordinator erase all
      Content-free logs
      No account no cloud
    Quality
      XCTest app 70 files
      Engine tests 49 files
      Golden-set device eval
      Python tooling Scripts
      GitHub Actions IPA
```

---

## 3. Layers

```mermaid
flowchart TB
  subgraph UI["SwiftUI Views (Views/, 160+ files)"]
    V1[Onboarding] --- V2[Home / Meetings] --- V3[Setup & Prep] --- V4[Live Recording]
    V5[Processing] --- V6[Meeting Record / MoM] --- V7[Actions] --- V8[Search] --- V9[Vidur] --- V10[Settings]
  end
  subgraph VM["@Observable ViewModels (ViewModels/)"]
    VM1[HomeVM] --- VM2[MeetingSetupVM] --- VM3[LiveRecordingVM] --- VM4[ProcessingPipelineVM]
    VM5[MeetingDetailVM] --- VM6[ActionItemsVM] --- VM7[SearchVM] --- VM8[SettingsVM] --- VM9[OnboardingVM]
  end
  subgraph SVC["App services (Services/, 23 folders)"]
    S1[Audio] --- S2[Transcription / live captions] --- S3[Analysis coordinator + job store]
    S4[Background] --- S5[Export / MoM / Minutes Studio] --- S6[Vidur orchestration]
    S7[Calendar / Tasks / Reminders] --- S8[Speakers] --- S9[LocalInbox / Deletion / Recovery] --- S10[Preferences / Permissions]
  end
  subgraph ENG["OfflineEngineKit (Swift package)"]
    E1[MeetingAnalysisPipeline] --- E2[LocalSpeech: WhisperKit + FluidAudio] --- E3[LocalLanguageModel: llama.cpp]
    E4[Reducer / MinutesBuilder / Hindi rules] --- E5[Vidur: Quick + RAG] --- E6[OfflineModelStore]
  end
  subgraph DATA["Persistence"]
    D1[(SwiftData store)] --- D2[(JSON sidecars: jobs, checkpoints, review, MoM, voices, prep, studio)] --- D3[(Audio, photos, chunks in Documents)] --- D4[(Verified model files)]
  end
  subgraph OS["Apple frameworks"]
    O1[AVFoundation] --- O2[Speech / SpeechAnalyzer] --- O3[EventKit] --- O4[BackgroundTasks] --- O5[UserNotifications] --- O6[Core ML / Metal / ANE] --- O7[ActivityKit] --- O8[FoundationModels optional]
  end
  UI --> VM --> SVC --> ENG
  SVC --> DATA
  ENG --> DATA
  SVC --> OS
  ENG --> OS
```

The rule: views stay thin, view models hold screen state on `@MainActor`, services own side effects behind protocols (with mocks for tests), and the engine is pure Swift with no SwiftUI or SwiftData imports. The engine is unit-tested without loading models: `MeetingAnalysisBackend` and `VidurRagSession` are the seams where tests plug in fakes.

---

## 4. App shell and navigation (`App/`, `Views/Navigation/`)

| Component | Role |
|---|---|
| `ManentApp` | `@main`. Builds the SwiftData `ModelContainer` (`ModelContainerFactory.createProductionContainer`). If a deletion journal exists, it finishes the interrupted erase before showing any UI. Handles diagnostic launch flags (`--diagnose-storage`, `--offline-benchmark`, `--offline-pipeline-smoke`, `--offline-hindi-smoke`, `--offline-evaluation`) |
| `ManentAppDelegate` | Registers the background scheduler. Flips `ComputeEnvironment.setGPUAvailable` on background/foreground, because iOS rejects GPU work from background apps. Routes a tap on a "minutes ready" notification to the right meeting (`completedMeetingID`) |
| `AppState` | Onboarding flag, active tab, badge count, global sheet (`AppSheet`) and alert (`AppAlert`) presentation |
| `NavigationRouter` | One navigation path per tab: `push`, `navigate`, `pop`, `popToRoot`, `handleDeepLink`, plus snapshot/restore of navigation state |
| `MainTabView` | **Meetings** (`HomeDashboardView`), **Actions** (`ActionItemsConsoleView`, with a badge for pending items), **Search** (`SearchConsoleView`, uses the iOS 18+ search tab role). Settings opens from the profile button and is not a tab |
| `RootView`, `RootSheetViews`, `RootAlertModifier` | Switch between onboarding and the main UI, and host app-wide sheets and alerts |
| `AppEnvironment` | The composition root. `ManentApp` builds it once and puts it in the SwiftUI environment (`\.appEnvironment`). It holds every app service and store (analysis pipeline, Vidur engine, job, model, record, review, minutes, voice, task, Vidur, calendar and other stores) and builds each `AnalysisCoordinator` and `DeletionCoordinator` |
| `RecordingRecoveryCenter` | At launch, finds recordings cut off by a crash or kill (`RecordingTakeJournal`) and offers to recover them as a new meeting or delete them |

---

## 5. Data model

### 5.1 SwiftData (`Models/`, schema in `ModelContainerFactory`)

```mermaid
erDiagram
  Meeting ||--o{ TranscriptSegment : "cascade"
  Meeting ||--o{ ActionItem : "cascade"
  Meeting ||--o{ Note : "cascade (text, bookmark, photo path)"
  Meeting ||--o| Summary : "overview, key points, decisions"
  Meeting }o--o{ Speaker : "attendees / voices"
  Meeting }o--o| Folder : nullify
  Meeting }o--o{ Tag : nullify
  Speaker ||--o{ TranscriptSegment : "spoke"
  Speaker ||--o{ ActionItem : "assignee"
```

Important `Meeting` fields: `title`, `createdAt`, `scheduledStartTime`, `duration`, `statusRaw` (scheduled / recording / processing / completed / archived), `audioRelativePath`, `seriesID` and `seriesName`, `agendaText`, `absentParticipantIDs`, `analysisState` (a string), `minutesNeedFinalization`, `offlineAnalysisData` (the encoded `MeetingAnalysisCheckpoint`, which holds the full minutes), `reviewedTaskIDsData`, `liveCaptionEvidenceData`, `analysisTimezone`.

`UserProfile` (name, role, avatar, voice profile) is stored locally outside SwiftData.

### 5.2 Lifecycle (`MeetingLifecycle.swift`)

The meeting's lifecycle state is **derived**: it is computed from status, audio, transcript, summary, `analysisState` and the finalization fingerprints. It is not stored as a field.

```mermaid
stateDiagram-v2
  [*] --> scheduled
  scheduled --> readyToRecord
  readyToRecord --> recording
  recording --> saved
  saved --> needsModels
  saved --> queued
  needsModels --> queued : download + verify
  queued --> processing
  processing --> failed
  failed --> queued : retry / repair
  processing --> speakerReview
  speakerReview --> draftReview
  processing --> draftReview
  draftReview --> finalized : checklist complete
  finalized --> draftReview : material edit
  [*] --> draftReview : notes-only meeting
```

Each state opens exactly one screen (`MeetingDestination`): `plan`, `captureSetup`, `recording`, `processing`, `reviewChecklist`, `finalMinutes`.

`MinutesReviewChecklist` must be complete before finalizing. It checks the source (transcript, typed notes, or missing), speakers, suggested tasks, agenda, attendance and decisions. Each check can also be accepted explicitly as empty ("accept unknown voices", "accept no agenda", and so on). Finalizing stores a content fingerprint. Any later material edit changes the fingerprint and returns the minutes to Draft.

### 5.3 Sidecar stores (JSON in Application Support)

All are versioned, written atomically, file-protected, excluded from backup, and implement `MeetingSidecarStore` (`remove(meetingID:)`, `eraseAll()`).

| Store | Contents |
|---|---|
| `AnalysisJobStore` | Durable job per meeting: state, stage, fingerprint, required models, attempts, `AnalysisFailure` (stable code + message + recovery action), execution lease |
| Pipeline checkpoints | `MeetingAnalysisCheckpoint` per stage, so a run resumes after a kill, plus preparation chunks and pre-analysis |
| `ReviewStateStore` | Per-meeting review checklist state |
| `MoMSidecarStore` | Edits to the Minutes of Meeting document (topics, outcomes, leave, sign-off) and every signed version (`MoMSignedVersion`) |
| `MinutesStudioStore` | Templates, letterhead and document settings |
| `VoiceProfileStore` | Voice embeddings per person and per meeting. Embeddings only, no audio. Learned only after the person agrees (`VoiceMemoryPreferences`) |
| `MeetingPrepStore` | Recurrence, coordinator, linked calendar event |
| `MeetingRecordStore`, `TaskResponseStore` | Per-meeting record: who the minutes were handed to, voice assignments, attendance, minutes opt-outs and people changes since sharing; and task responses the user wrote down |
| `RecordingTakeJournal` | In-flight recording journal used for crash recovery |

`DeletionCoordinator` and `UserContentInventory` delete a meeting or erase everything, using a journal so the deletion can resume after a crash. They remove audio, photos, chunks, checkpoints, exports and every sidecar. Public model files are kept.

---

## 6. Capture (`Services/Audio`, `Services/Transcription`, `Views/Recording`)

```mermaid
flowchart LR
  MIC[Microphone] --> ENG[AVAudioEngine tap<br/>AudioRecordingService]
  ENG -->|writes directly| M4A[(Canonical .m4a)]
  ENG --> BUF[AsyncStream of PCM buffers]
  BUF --> PUMP[RecordingChunkPump<br/>never awaits inference]
  PUMP --> CHUNKS[(Sealed ~30 s chunks<br/>RollingAudioChunkWriter)]
  CHUNKS --> PRE[RecordingPreprocessingWorker<br/>bounded, cancellable]
  PRE --> PIPE[MeetingAnalysisPipeline.prepareRecordingChunk<br/>Whisper during recording]
  BUF --> ROUTER[CaptionAudioRouter]
  ROUTER --> EN[en-IN recognizer]
  ROUTER --> HI[hi-IN recognizer]
  EN --> HUB[CaptionLanguageHub]
  HI --> HUB
  HUB --> ARB[LiveCaptionLanguageArbiter<br/>picks language per phrase]
  ARB --> ST[LiveCaptionStitcher] --> FEED[LiveTranscriptFeedView]
  FEED -.->|saved as liveCaptionEvidence| PIPE
```

- **`AudioRecordingService`**: AVAudioSession plus AVAudioEngine. Start, pause, resume, stop, cancel. Publishes a meter stream for the waveform and handles route changes and interruptions.
- **`RecordingChunkPump` / `RollingAudioChunkWriter`**: seal overlapping chunks while recording continues. Tapping Stop returns promptly because the pump never waits for inference.
- **`RecordingPreprocessingWorker`**: transcribes sealed chunks during the meeting, when memory allows (`defaultAdmission`). Those windows are reused later, so the final transcript only needs to process the parts not yet covered.
- **Live captions**: SpeechAnalyzer/SpeechTranscriber on iOS 26, on-device `SFSpeechRecognizer` on older iOS. English and Hindi recognizers run on the same audio, and the arbiter picks one per phrase using `LiveCaptionLexicon`. Live captions are provisional. The saved transcript always comes from Whisper.
- **Recording problems** (Figma 07b): `RecordingConditionsMonitor` watches route changes, silence, battery and free space and only raises notices; `RecordingNoticesModifier` shows them on the recording screen. `RecordingNoticeSheet` asks how people are told they are being recorded before the first take.
- **`LiveRecordingViewModel`** (split across several files): timer, waveform levels, live transcript, notes, bookmarks, photos (`LiveMediaCaptureSheet`), speaker chips, pause/resume, and confirmations for Stop (save) and × (delete).
- `CanonicalRecordingValidator` checks the saved file. `RecordingMetrics` logs counts and timings with no meeting content.

---

## 7. Offline engine (`OfflineEngineKit`)

### 7.1 Models (`models.json`, `OfflineModelStore`)

| ID | Model | Size | Used for |
|---|---|---|---|
| `whisper-large` | Whisper large-v3 turbo (626 MB Core ML build) via WhisperKit | 629 MB | Final transcript |
| `diarization` | FluidAudio offline segmentation + WeSpeaker embeddings + VBx clustering | 22 MB | Who spoke when, plus voice vectors |
| `qwen-1.7b` | Qwen3 1.7B Q4_K_M GGUF via llama.cpp | 1.28 GB | Minutes JSON and Vidur answers |
| `whisper-small` | Whisper small | 489 MB | Still listed in the manifest but not required by `requiredProfiles`. Probably kept so `removeRetiredModels` can find and delete old copies |

`ModelReadiness` is one of absent, downloading, verifying, ready, corrupt or incompatible. **ready** means every file was checked against its SHA-256. `ResumableModelDownloader` downloads in byte ranges so a dropped connection doesn't restart the transfer. `repair` quarantines corrupt files and reinstalls atomically. `ModelMemoryAdmission` refuses to load a model when memory is short. Only one large model stays loaded at a time: the speech engine is released before the language model loads.

### 7.2 `MeetingAnalysisPipeline` (actor, 1,158 lines)

```mermaid
flowchart TD
  A[run meetingID, audio] --> SIG[Source signature: file, size, date, tz, language,<br/>model revisions, prompt version, reviewed turns hash]
  SIG --> CK{Checkpoint with<br/>same signature?}
  CK -->|yes| RESUME[Resume at saved stage]
  CK -->|no| T
  RESUME --> T
  T["1. Transcription<br/>reuse windows from recording → SpeechRegionPlanner splits at pauses →<br/>each region detects language (SpeechLanguageResolver) →<br/>Whisper decode primed with names/agenda (SpeechVocabulary) →<br/>retry where Whisper and live captions disagree"] -->|save checkpoint| S
  S["2. Speakers (optional)<br/>FluidAudio diarizeWithEmbeddings → assignSpeakers to turns.<br/>On failure: warning, unnamed speakers, keep going"] -->|save checkpoint| STOP{stopAfterSpeakers?}
  STOP -->|yes| SR[Return for speaker review]
  STOP -->|no| AN
  AN["3. Analysis<br/>PromptNormalizer (Devanagari → Roman for the 1.7B model) →<br/>fittedAnalysisChunks (token-bounded) → LocalLanguageModel.analyze<br/>(GBNF grammar → JSON) → TaskFinding / TaskGrounding →<br/>HindiMeetingExtractor rules → MeetingAnalysisReducer →<br/>MinutesBuilder / MinutesComposer"] -->|save per chunk| DONE[completed checkpoint]
```

Key behaviour:
- **Resumable**: every stage writes a checkpoint. Editing the transcript changes the signature, so stale checkpoints are not reused, and the reviewed transcript skips ASR and diarization.
- **Evidence-bound**: every task and decision must quote the transcript or it is dropped. `TaskGrounding` checks that the owner and deadline really come from the quoted lines. `MinutesDates` turns spoken deadlines ("kal tak", "Friday") into ISO dates.
- **Background-safe**: if iOS takes the GPU away mid-chunk, `ComputeEnvironment` moves the chunk to the CPU and re-runs it instead of falling back to rules.
- **Bounded**: recordings up to 60 minutes. Only one analysis runs at a time. Output that hits the token limit is recovered by `PartialAnalysisSalvage`.
- `reprocessTranscript` regenerates minutes from the saved transcript without running ASR again.
- `answer(question:turns:)` gives older call sites grounded answers over the transcript.

### 7.3 Language and Hindi support

`HindiText` (tokenizer and word classes), `HindiMeetingExtractor` (grammar rules for Hindi requests, owners, cancellations), `HindiRomanizer` (shows Devanagari as Hinglish, display only), `MinutesNames` and `MinutesDates`. The design gives the small model only the work it does well. Deterministic rules handle owners, deadlines and Hindi phrasing.

---

## 8. Orchestration of processing (`Services/Analysis`, `Services/Background`)

```mermaid
sequenceDiagram
  participant UI as MeetingProcessingView
  participant VM as ProcessingPipelineViewModel
  participant CR as ContinuedAnalysisRun
  participant AC as AnalysisCoordinator
  participant JS as AnalysisJobStore
  participant MS as OfflineModelStore
  participant P as MeetingAnalysisPipeline
  participant DB as SwiftData
  UI->>VM: start / Process Now
  VM->>CR: own run beyond screen lifetime
  CR->>AC: run(meetingID, owner)
  AC->>AC: prepare (validate audio, fingerprint)
  AC->>MS: readiness of required models
  alt models missing
    AC-->>VM: modelsRequired → "Download & Continue"
    VM->>AC: downloadAndVerify (install / repair)
  end
  AC->>JS: claim lease
  AC->>P: run(... progress)
  P-->>AC: stage updates (transcription → speakers → analysis)
  AC->>JS: transition per stage
  P-->>AC: checkpoint
  AC->>DB: SpeakerVoiceNaming.apply, replaceTranscript, commitMinutes
  AC->>JS: complete (or fail with stable code / pause on cancel)
  AC-->>UI: snapshot → route to speaker review / checklist
```

- **`AnalysisCoordinator`**: the single path for foreground runs, background runs and diagnostics. `prepare`, `modelStatus`, `downloadAndVerify`, `enqueue`, `run`, `reprocessMinutes`. Failures map to `AnalysisFailureCode` values: `sourceUnavailable`, `audioUnreadable`, `noSpeech`, `modelAbsent`, `modelCorrupt`, `resourceConstrained`, `checkpointCorrupt`, `persistenceFailed`, `leaseConflict`, `schedulingFailed`, and others.
- **`AnalysisJobStore`**: job states are `needsModels`, `downloading`, `verifying`, `queued`, `running`, `paused`, `failed`, `speakerReview` and `completed`. The lease stops two runners (for example foreground and background) from processing the same meeting.
- **`ContinuedAnalysisRun`**: keeps a run alive after the user leaves the processing screen. On iOS 26 it uses a continued-processing task, which shows progress on the Lock Screen.
- **`OfflineAnalysisBackgroundScheduler`**: a `BGProcessingTask` adapter. It resumes queued jobs, imports the old UserDefaults queue, and posts a local notification when minutes are ready.

---

## 9. Meeting record and documents (`Views/Detail`, `Services/Export`, `Services/MinutesStudio`)

- **Record pages**: `MeetingRecordHeader` switches between the Minutes, Actions and Decisions segments (`MeetingMinutesView`, `MeetingActionsList`, `MeetingDecisionsList`). Secondary screens: Transcript & audio (`MeetingTranscriptScreen`, `TranscriptAudioController`, tap a line to seek, edit cards), People (`Views/Detail/People`: `MeetingPeopleScreen`, `MeetingPersonScreen`, `MeetingVoiceSheet`, backed by `MeetingPeopleEditor` in `Services/People`: name, assign, merge, split and remove voices, remove lines, rename in one meeting, hand over work), Decisions (detail with the supporting quote and audio), Task review (accept or reject AI-suggested tasks), Edit minutes, and the Review checklist.
- **Attendance**: `MeetingAttendanceBook` is the single place to read and write how someone attended (`MeetingAttendance`). It stores the value in `MeetingRecordStore` and mirrors it into `Meeting.absentParticipantIDs`, the formal minutes' leave list and the Minutes Studio config, which older code and exports still read.
- **Changes after sharing**: people edits made after a share are logged in `MeetingRecordData.changesSinceShare`. The record then shows "Shared · Edited since" and Send Correction (`MinutesCorrectionSheet`), and the next shared copy starts with the list of changes (`MinutesCorrection`). Before any share, `MinutesBeforeShareSheet` lists people without an email and attendees who never spoke.
- **Speaker identity**: `SpeakerVoiceNaming` matches new voice embeddings against stored `VoiceProfile`s (`VoiceMatcher`: cosine similarity plus optimal assignment). When the user names a voice and has agreed to remember voices (`RememberVoicesSheet`, Settings › Voices), the profile learns from it, so the next meeting with the same people suggests names automatically.
- **Minutes of Meeting**: `MoMDocumentBuilder` builds `MoMDocumentModel`, the one reviewed representation. The screen (`MoMDocumentScreen`), the PDF (`MoMPDFRenderer`, A4 pages) and the share text all render the same model. `MoMEditor` sends every edit through one place and invalidates finalization when an edit is material. Each signature keeps a frozen copy of the signed text, so amending signed minutes starts the next version and Version History can show and compare every signed version (`MoMVersionViews`, `TextLineDiff`). A handwritten signature (`SignatureStore`) and the organization letterhead (`OrganizationProfileStore`, `MinutesPDFRenderer`) are supported.
- **Minutes Studio**: templates by meeting type, document builder, attendance, preview and letterhead/logo settings.
- **Share and export**: `MinutesShareFlow` and `MinutesSendSheet`. The app records "Sent" only when Mail reports `.sent`. Other share-sheet completions are recorded as Shared or Exported (`MinutesShareOutcome`, `MeetingRecordStore`). `ExportService` writes PDF, Markdown and plain text from the same reviewed content.
- **Approval and series**: `MinutesApproval` (review checklist before submission) and `SeriesDiff` / `SeriesComparisonView` (what changed between meetings in the same series).

---

## 10. Vidur assistant

```mermaid
flowchart TD
  Q[Question typed in Vidur sheet] --> N[VidurQuestionNormalizer<br/>typos, shorthand, glued words]
  N --> R{VidurConversationRouter}
  R -->|hi / thanks| ST[VidurSmallTalk]
  R -->|"schedule a review tomorrow"| CMD[VidurCommandParser → VidurActions<br/>confirmation card before any change]
  R -->|question| QP[VidurQuestionParser<br/>people, dates, status, intent]
  QP --> QA[VidurQuickAnswerer<br/>saved minutes, tasks, attendance — ms]
  QA -->|confident fact| SHOW[Show at once]
  SHOW -->|model warm, phone cool, short| RW[Qwen3 rewords it<br/>VidurRagGuard: no new names or numbers]
  QA -->|open-ended / why / how / nothing found| IDX[VidurRagIndex<br/>facts, decision, action, issue, transcript windows<br/>+ Romanized Hindi keys]
  IDX --> RET[VidurRagRetriever<br/>BM25 + metadata ranker → RRF k=60 → top 6]
  RET --> PR[VidurRagPromptBuilder<br/>ChatML, 1,100-token budget, answer.gbnf]
  PR --> LLM[Qwen3 1.7B streamed<br/>LocalLanguageModel.generateRag]
  LLM --> PARSE[VidurRagAnswerParser + VidurStreamGate]
  PARSE --> OUT[Answer card + cited source chips<br/>chip plays audio at that moment]
  QA -.->|no hit in this meeting| WIDE[VidurScopeWidening → series → all meetings]
```

- Orchestrated by `VidurTieredAnswerService` (app). The pure logic lives in `OfflineEngineKit/Vidur` and `Vidur/Rag`.
- `AppleIntelligenceAnswerer` is an optional extra tier, used only on phones with Apple Intelligence.
- Hygiene: `VidurAnswerHygiene` / `VidurAnswerPolish` keep internal labels like "Speaker 1" or block IDs out of answers. `VidurGist` reports what was said without quoting the transcript wholesale.
- Experience: `VidurExperience` (greeting, insight line, suggestions from real data), `VidurSessionStore` (chat per scope), and the scope pill (This meeting / Meeting + series / All meetings).
- `VidurLatencyProbe` logs one line per answer with tier and timings, no content.
- Full detail: `docs/VIDUR.md`.

---

## 11. Planning, tasks, search, settings

| Area | Main pieces |
|---|---|
| Create | `NewMeetingSheet` → Quick Meet / Schedule (`ScheduleMeetingView`, `MeetingTemplatePicker`, `PrepAgendaEditor`, `AddPeopleSheet`) / Import (`AudioImportView`: validates format, size and free space, then copies and processes) |
| Series and calendar | `MeetingRecurrence`, `MeetingRepeatEditing`, `MeetingRepeatService`, `MeetingFollowUpLink`, `PlannedAgenda`, `AppleCalendarService` (EventKit) |
| Home | `HomeViewModel` + `HomeDashboardView`: upcoming meetings, recent meetings with state badges (processing / speaker review / draft / final), filters, swipe actions |
| Actions | `ActionItemsViewModel`, `ActionListLogic` (sections by owner or creator, ordering), `ActionDraft`, `NewActionSheet`, `ActionTaskDetailView`, `TaskResponseStore`, Reminders sync (`RemindersSyncServiceProtocol`) |
| Search | `SearchViewModel` + `SearchConsoleView`: searches titles, transcripts, minutes and tasks across meetings, with jump-to-timecode |
| Settings | Profile, minutes language, Hindi script display, Vidur model and answer length, local recordings and storage, letterhead and signature, contacts, notifications inbox (`LocalInbox`, built only from saved data), microphone test, offline benchmark, about and licences, erase all |
| Onboarding | Welcome carousel → local profile (optional) → permissions primer (microphone, speech, notifications, calendar; each optional). No sign-in |
| Design system | `Theme`, `Typography`, `Spacing`, plus components (buttons, cards, badges, inputs, waveform bar, `ImportantGlow`, toolbar styles) |

---

## 12. Engineering notes: strengths and risks

**Strengths**
1. **Recovery is designed in from the start.** Durable jobs with leases, per-stage checkpoints, a crash journal for recordings and a journal for deletions mean a kill at any point leaves a recoverable state. Few student-built apps get this right.
2. **Evidence-first extraction.** Requiring every task and decision to quote the transcript, and re-checking the owner and deadline (`TaskGrounding`), is a sound way to limit hallucinations from a 1.7B model.
3. **Testable seams.** The engine is pure Swift with fake backends. That is why Vidur retrieval, prompts and the reducer can be tested on CI Macs that have no Neural Engine.
4. **Privacy holds up in the details**: content-free logs, file protection, exclusion from backup, and an erase-all that covers sidecar files.

**Risks and gaps worth fixing**
1. **The stored lifecycle value is still a string.** `Meeting.analysisState` keeps its raw string so existing stores need no migration, but app code reads and writes it through the typed `Meeting.analysisPhase` (`MeetingAnalysisPhase`), and `MeetingLifecycle` switches over that enum. A new phase now has to be added to the enum, so the compiler catches every place that routes on it.
2. **Three test hooks remain in `LiveRecordingViewModel`.** `simulateTimerTick`, `simulateAudioPowerUpdate` and `simulateSpeechChunk` drive real state in the view-model tests and are marked as test support. The hooks that only faked state (route badges, network drop, silence decay, the settings network flag, the meeting-detail summary and audio hooks) have been removed, along with the old edit, reassignment, gallery and Ask AI sheet state in `MeetingDetailViewModel`.
3. **Three minutes renderers coexist.** `ExportService` (`DocumentSnapshot`: share and export-all PDF, Markdown and plain text), `MoMPDFRenderer` (the formal Minutes of Meeting document) and `MinutesPDFRenderer` (Minutes Studio) each lay out the minutes. They read the same reviewed content, but their layouts differ, so a shared PDF can look different from the formal document. Choosing one canonical document is a product decision (what recipients should receive), and it needs a check on the device before the other renderers are deleted.
4. **The `.shared` defaults remain only as test and fallback seams.** `AppEnvironment` (`App/AppEnvironment.swift`) is the composition root. `ManentApp` builds it once, passes it down with `.environment(\.appEnvironment, …)` and hands it to the background scheduler and the Vidur answer service at launch. It gathers every app service and store: the analysis pipeline and Vidur engine, the job, model and meeting record stores, processing auto-start, the continued run, review states, approvals, minutes-of-meeting sidecars, Minutes Studio, voice profiles, task replies and history, signatures, Vidur preferences and sessions, connectivity, meeting prep and the Apple Calendar connection. It builds every `AnalysisCoordinator` and `DeletionCoordinator`. Views pass it into the view models they create, including those made in a view's `init` (they take a `services:` argument) and meeting setup (`MeetingSetupViewModel.use(_:)`). Views also pass its stores into helpers such as `MeetingAttendanceBook`, `MoMDocumentBuilder`, `MeetingLifecycleResolver`, `ExportService` and `SpeakerVoiceNaming`. The `.shared` accessors and the `= .shared` / `= .live` default arguments stay so tests, previews and visual fixtures still compile; production paths pass the environment explicitly. Two singletons are intentionally left out. `TranscriptReuseRegistry.shared` is written by `OfflineEngineKit`'s pipeline itself, so the app must read the same instance. `ContinuedAnalysisRun` refers to `.shared` from its own system callbacks. Risk: a new view or view model that forgets to pass `services` silently gets the live defaults, which is correct today but hides the dependency. Review new `= .shared` defaults with that in mind.
5. **Schema migration has no fixture yet.** The store is versioned (`SchemaV1` and an empty `ManentMigrationPlan` in `ModelContainerFactory`). Before the first `SchemaV2`, add a test that opens a store written by the released build, so the first real migration runs against real data.
6. **Stale documents.** The original milestone plan has been removed; this file is the current description of the app.
7. **Speed numbers are mostly not measured end to end.** `docs/VIDUR.md` says Vidur latency is calculated from per-token speeds. Before you quote numbers in a report or viva, measure them on the iPhone 15 (`Scripts/device_benchmark.py`) and report WER, speaker error and task precision/recall on a labelled golden set (`docs/EVALUATION.md`). Real multi-speaker Hinglish accuracy is the claim that most needs evidence.

---

## 13. Tests and tooling

| Suite | Files | Covers |
|---|---|---|
| `ManentTests/` | 70 | E2E flows (recording → summary, actions, export, search, onboarding), view models, services, meeting record, Vidur tiering, recording, settings |
| `OfflineEngineKit/Tests/` | 49 | Analysis contract and sanitization, reducer, checkpoint recovery, task precision, Hindi minutes and romanizer, speech region and language, model verification, resumable download, memory admission, voice matching, and Vidur (quick, RAG index/retriever/prompt/answer/evaluation, real conversations) |
| `Scripts/` (Python) | 30 | Project verification and pbxproj sync, model manifest generation, llama.cpp preparation, CI model install, simulator and device evaluation, WER and task scoring, synthetic meetings, IPA validation, release tools |
| `.github/workflows` | 3 | `build_ios.yml` (build, tests, smoke test, IPA), `eval.yml` (manual accuracy run), `release.yml` |

---

## Appendix A — Complete type and function catalog

Generated from the source by `Scripts/docs_catalog.py` on 2026-12-19: 424 Swift files, 2799 `func` declarations (app target + OfflineEngineKit; tests excluded). Each line lists the file, its line count, the types it declares, and every function name it declares (overloads shown once). Regenerate rather than hand-edit.

### `Manent/App/` — 9 files, 33 functions

- **AppDiagnostics.swift** (16 lines) · types: `AppDiagnostics`
  functions: `requested`
- **AppEnvironment.swift** (118 lines) · types: `AppEnvironment`, `AppEnvironmentKey`
  functions: `analysisCoordinator`, `deletionCoordinator`
- **AppState.swift** (113 lines) · types: `AppSheet`, `AppAlert`, `AppState`
  functions: `completeOnboarding`, `resetOnboarding`, `handleTabReselection`, `updateBadgeCount`, `presentSheet`, `dismissSheet`, `showAlert`, `dismissAlert`
- **ManentApp+VisualFixtures.swift** (176 lines) · types: `ProfileVisualFixture`, `MeetingFixtureState`
  functions: `profileVisualFixture`, `createProfileFixture`, `homeVisualFixture`, `createHomeFixture`, `add`, `meetingVisualFixture`, `createMeetingFixture`, `recordingVisualFixture`
- **ManentApp.swift** (228 lines) · types: `ManentApp`
  functions: `startupFailureReference`, `resumeDeletion`
- **ManentAppDelegate.swift** (47 lines) · types: `ManentAppDelegate`
  functions: `application`, `trackGPUAvailability`, `userNotificationCenter`
- **NavigationRouter.swift** (116 lines) · types: `NavigationRestorationSnapshot`, `NavigationRouter`
  functions: `push`, `navigate`, `pop`, `popToRoot`, `handleDeepLink`, `createRestorationSnapshot`, `restore`
- **NavigationTypes.swift** (16 lines) · types: `TabIdentifier`, `NavigationDestination`
- **SaveFailureAlert.swift** (26 lines) · types: `SaveFailureAlert`
  functions: `present`

### `Manent/DesignSystem/` — 3 files, 6 functions

- **Spacing.swift** (82 lines) · types: `Spacing`, `Radius`, `Elevation`, `ShadowConfig`
  functions: `applyShadow`
- **Theme.swift** (147 lines) · types: `Theme`, `Colors`
  functions: `adaptive`
- **Typography.swift** (98 lines) · types: `TypographyStyle`, `Typography`, `ScaledSystemFont`
  functions: `textStyle`, `body`, `typography`, `scaledFont`

### `Manent/DesignSystem/Components/` — 5 files, 20 functions

- **ImportantGlow.swift** (174 lines) · types: `ImportantGlowPalette`, `ImportantAngleReader`, `ImportantGlowBorder`, `ImportantBadge`, `Style`
  functions: `angle`, `body`, `gradient`, `importantGlowBorder`
- **InitialsAvatar.swift** (54 lines) · types: `InitialsAvatar`, `Lettering`
- **PageHeader.swift** (117 lines) · types: `ManentPageHeader`, `HeaderCircleModifier`, `ProfileAvatarView`, `ProfileHeaderButton`
  functions: `body`, `fallback`, `headerCircle`, `hasRealName`
- **SystemSheets.swift** (69 lines) · types: `ActivityShareSheet`, `MailComposeView`, `Coordinator`
  functions: `makeUIViewController`, `updateUIViewController`, `makeCoordinator`, `mailComposeController`
- **ToolbarButtonStyles.swift** (75 lines) · types: `ToolbarConfirmButtonStyle`, `ToolbarProminentTextButtonStyle`, `ToolbarGlass`
  functions: `body`, `legacy`, `toolbarProminentTextButtonStyle`, `toolbarConfirmButtonStyle`

### `Manent/DesignSystem/Components/Badges/` — 1 files, 0 functions

- **Badges.swift** (77 lines) · types: `StatusBadge`, `Kind`

### `Manent/DesignSystem/Components/Buttons/` — 1 files, 0 functions

- **Buttons.swift** (86 lines) · types: `PrimaryButton`, `GhostButton`

### `Manent/DesignSystem/Components/Inputs/` — 1 files, 0 functions

- **Inputs.swift** (45 lines) · types: `CustomTextField`

### `Manent/Models/` — 17 files, 27 functions

- **ActionItem.swift** (202 lines) · types: `ActionPriority`, `ActionItem`
  functions: `toggleCompleted`
- **AudioQuality.swift** (37 lines) · types: `AudioQuality`
- **FilterOptions.swift** (99 lines) · types: `MeetingFilter`, `ActionItemFilter`, `SearchScope`
  functions: `matches`
- **Folder.swift** (35 lines) · types: `Folder`
- **Meeting+TaskSuggestions.swift** (98 lines) · types: `MeetingTaskSuggestion`
  functions: `reviewTask`
- **Meeting.swift** (230 lines) · types: `Meeting`
  functions: `relocated`, `setAudioFileURL`, `relativeAudioPath`, `addParticipant`, `removeParticipant`, `toggleFavorite`, `canTransition`, `transition`, `addTranscriptSegment`, `addActionItem`, `addNote`
- **MeetingAnalysisPhase.swift** (37 lines) · types: `MeetingAnalysisPhase`
- **MeetingError.swift** (22 lines) · types: `MeetingError`
- **MeetingLifecycle.swift** (158 lines) · types: `MeetingLifecycleState`, `MeetingDestination`, `MeetingLifecycleInput`, `MeetingLifecycleResolution`, `MeetingLifecycleResolver`
  functions: `resolve`, `reviewDisplayStatus`
- **MeetingStatus.swift** (58 lines) · types: `MeetingStatus`
  functions: `canTransition`
- **MinutesReview.swift** (262 lines) · types: `MinutesSourceKind`, `ReviewAcknowledgement`, `MinutesReviewItem`, `MinutesReviewCheck`, `MinutesReviewChecklist`, `MinutesReviewContentSnapshot`, `TranscriptLine`, `NoteLine`, `ActionLine`, `MinutesFingerprintPayload`, `Action`
  functions: `evaluate`, `actionSortKey`, `make`, `decisionLines`, `milliseconds`, `clean`
- **Note.swift** (40 lines) · types: `Note`
- **Speaker.swift** (107 lines) · types: `Speaker`
  functions: `displayName`
- **Summary.swift** (50 lines) · types: `Summary`
- **Tag.swift** (29 lines) · types: `Tag`
- **TranscriptSegment.swift** (67 lines) · types: `TranscriptSegment`
  functions: `updateText`
- **UserProfile.swift** (73 lines) · types: `UserProfile`, `CodingKeys`

### `Manent/Services/Analysis/` — 8 files, 81 functions

- **AnalysisCoordinator+Repair.swift** (67 lines)
  functions: `repairPromptExampleLeaks`, `itemCount`
- **AnalysisCoordinator+Reprocess.swift** (153 lines) · types: `SavedMinutes`, `ReprocessDrafts`
  functions: `reprocessMinutes`, `commitReprocessDraft`, `restoreMinutes`, `savedTurns`
- **AnalysisCoordinator.swift** (485 lines) · types: `AnalysisCoordinator`, `MeetingAnalysisRunning`
  functions: `prepare`, `snapshot`, `modelStatus`, `markModelsRequired`, `downloadAndVerify`, `enqueue`, `run`, `commitDraftMinutes`, `reached`, `commitTranscriptCheckpoint`, `unreviewedCorrections`, `minutesFields`, `commitMinutes`, `applyMinutes`, `writeMinutes`, `isPlaceholderAgenda`, `replaceTranscript`, `fetchMeeting`, `requiredProfiles`, `persistPreparationFailure`, `sourceFingerprint`, `requiredSnapshot`, `mapFailure`, `uniqueTexts`
- **AnalysisJobStore.swift** (397 lines) · types: `AnalysisJobState`, `AnalysisStage`, `AnalysisExecutionOwner`, `AnalysisRecoveryAction`, `AnalysisFailureCode`, `AnalysisFailure`, `AnalysisModelRequirement`, `AnalysisJobRecord`, `AnalysisJobLease`, `AnalysisJobStoreError`, `AnalysisJobStore`, `Envelope`
  functions: `stable`, `all`, `get`, `upsert`, `enqueue`, `claim`, `transition`, `setState`, `release`, `complete`, `fail`, `pause`, `remove`, `eraseAll`, `isEmpty`, `mutateLease`, `load`, `save`
- **AnalysisPipelineRunning.swift** (104 lines) · types: `AnalysisModelStatus`, `AnalysisPipelineRunning`, `AnalysisCoordinatorError`
  functions: `run`, `savedCheckpoint`, `speakerWarning`, `analysisReuseCounts`, `analysisFallbackSummary`, `stageTimings`
- **MinutesReprocessing.swift** (20 lines) · types: `MinutesReprocessing`
  functions: `contains`, `begin`, `end`
- **ProcessingAutoStart.swift** (21 lines) · types: `ProcessingAutoStart`
  functions: `request`, `consume`
- **ScreenWakeLock.swift** (60 lines) · types: `ScreenWakeLock`, `Hold`
  functions: `hold`, `reassert`, `allowSleep`, `releaseOne`, `release`

### `Manent/Services/Audio/` — 10 files, 74 functions

- **AudioPlaybackService.swift** (216 lines) · types: `AudioPlaybackService`
  functions: `loadAudio`, `play`, `pause`, `stop`, `seek`, `addTimeObserver`, `removeTimeObserver`, `startPolling`, `stopPolling`, `notifyObservers`, `audioPlayerDidFinishPlaying`
- **AudioPlaybackServiceProtocol.swift** (71 lines) · types: `PlaybackState`, `AudioPlaybackError`, `AudioPlaybackServiceProtocol`
  functions: `loadAudio`, `play`, `pause`, `stop`, `seek`, `addTimeObserver`, `removeTimeObserver`
- **AudioRecordingService.swift** (476 lines) · types: `AudioRecordingService`
  functions: `startRecording`, `pauseRecording`, `resumeRecording`, `stopRecording`, `cancelRecording`, `processAudioBuffer`, `observeAudioSessionNotifications`, `handleAudioSessionInterruption`, `enterInterruptedState`, `yieldInterruption`, `finishInterruptionStreams`, `finishBufferStreams`
- **AudioRecordingServiceProtocol.swift** (107 lines) · types: `RecordingState`, `RecordingInterruptionCode`, `RecordingInterruptionEvent`, `AudioRecordingError`, `AudioRecordingServiceProtocol`
  functions: `startRecording`, `pauseRecording`, `resumeRecording`, `stopRecording`, `cancelRecording`
- **CanonicalRecordingValidator.swift** (62 lines) · types: `CanonicalRecordingInfo`, `CanonicalRecordingValidationError`, `CanonicalRecordingValidator`
  functions: `validate`
- **RecordingChunkPump.swift** (108 lines) · types: `RecordingChunkPump`
  functions: `start`, `finishAfterSourceEnds`, `cancelAndDiscard`, `offerForPreprocessing`
- **RecordingConditionsMonitor.swift** (143 lines) · types: `RecordingConditionsMonitor`, `Banner`, `Decision`
  functions: `start`, `stop`, `dismissBanner`, `observe`, `routeChanged`, `checkBattery`, `checkStorage`
- **RecordingMetrics.swift** (90 lines) · types: `RecordingMetrics`, `RecordingMetricsCollector`
  functions: `recordElapsed`, `recordCanonicalAudio`, `recordChunkSealed`, `recordPreprocessed`, `recordPreprocessingSkipped`, `recordPreprocessingFailure`, `recordStopLatency`, `recordInterruption`, `recordWriteFailure`, `logSummary`, `recordingWithLock`
- **RecordingPreprocessingWorker.swift** (175 lines) · types: `RecordingChunkPreprocessing`, `RecordingPreAnalysisContext`, `PipelineRecordingChunkPreprocessor`, `RecordingPreprocessingWorker`
  functions: `prepare`, `preAnalyze`, `start`, `cancel`, `defaultAdmission`
- **RollingAudioChunkWriter.swift** (175 lines) · types: `RecordingAudioChunk`, `RecordingAudioChunkManifest`, `RollingAudioChunkWriter`
  functions: `append`, `finish`, `discard`, `beginChunk`, `sealActiveChunk`, `retainOverlap`, `copy`, `persistManifest`

### `Manent/Services/Background/` — 2 files, 33 functions

- **ContinuedAnalysisRun.swift** (265 lines) · types: `ContinuedAnalysisRun`, `Active`
  functions: `isRunning`, `stage`, `start`, `report`, `cancel`, `finish`, `continuedTaskIdentifier`, `submitContinuedTask`, `attach`, `systemExpired`, `band`, `subtitle`, `updateSystemProgress`, `startTicker`, `didEnterBackground`, `gracePeriodExpired`, `endGracePeriod`
- **OfflineAnalysisBackgroundScheduler.swift** (276 lines) · types: `OfflineAnalysisBackgroundScheduler`
  functions: `useApplicationContainer`, `stage`, `isRunning`, `status`, `scheduleInitialSetup`, `register`, `schedule`, `remove`, `submit`, `queuedJobsRequireNetwork`, `handle`, `legacyMeetingIDs`, `importLegacyQueueIfNeeded`, `persistSchedulerFailure`, `refreshCache`, `postCompletionNotification`

### `Manent/Services/Calendar/` — 8 files, 49 functions

- **AppleCalendarService.swift** (109 lines) · types: `CalendarAccess`, `CalendarServiceError`, `CalendarServicing`, `AppleCalendarService`
  functions: `requestFullAccess`, `upsertEvent`
- **MeetingFollowUpLink.swift** (127 lines) · types: `MeetingFollowUpLink`, `Series`
  functions: `isRecorded`, `date`, `series`, `stamp`, `apply`, `previousRecorded`, `candidates`, `isSimilarTitle`, `normalizedTitle`, `isSimilar`, `significantWords`, `dayMonth`, `pillText`
- **MeetingOccurrenceScheduler.swift** (96 lines) · types: `MeetingOccurrenceScheduler`
  functions: `scheduleNext`, `insertOccurrence`, `generateDueOccurrences`
- **MeetingPrepStore.swift** (154 lines) · types: `MeetingPrepRecord`, `MeetingPrepStore`
  functions: `defaultFileURL`, `loadIfNeeded`, `record`, `recurrence`, `coordinatorID`, `update`, `remove`, `eraseAll`, `repeatSummary`, `persist`, `write`
- **MeetingRecurrence.swift** (85 lines) · types: `MeetingRecurrence`, `Unit`
  functions: `title`, `nextOccurrence`, `step`
- **MeetingRepeatEditing.swift** (47 lines) · types: `MeetingRepeatEditing`
  functions: `removeStaleOccurrence`
- **PlannedAgenda.swift** (62 lines) · types: `PlannedAgenda`
  functions: `planned`, `derivedAgenda`, `isCopiedFromSeries`, `repairCopiedAgendas`, `normalized`
- **SeriesDiff.swift** (248 lines) · types: `SeriesActionSnapshot`, `SeriesMeetingSnapshot`, `SeriesDiffEntry`, `SeriesDiff`, `SeriesDiffEngine`
  functions: `make`, `normalize`, `agendaItems`, `compare`, `entry`, `present`, `unique`, `uniqueActions`

### `Manent/Services/Connectivity/` — 1 files, 2 functions

- **ConnectivityMonitor.swift** (99 lines) · types: `ConnectivityKind`, `ConnectivitySnapshot`, `DownloadNetworkDecision`, `DownloadAccessPolicy`, `ConnectivityMonitor`
  functions: `map`, `decision`

### `Manent/Services/Diagnostics/` — 2 files, 11 functions

- **DiagnosticMeetingLauncher.swift** (80 lines) · types: `DiagnosticMeetingLauncher`, `Request`
  functions: `request`, `newestMeeting`, `runIfRequested`
- **EvaluationRunner.swift** (189 lines) · types: `EvaluationRunner`, `Options`, `LabelContext`
  functions: `line`, `options`, `evaluationRoot`, `audioFile`, `labelContext`, `deviceIdentifier`, `reportEnvironment`, `runAll`

### `Manent/Services/Export/` — 3 files, 19 functions

- **ExportAllSelection.swift** (44 lines) · types: `ExportAllRange`, `ExportAllSelection`
  functions: `cutoff`, `isFinalized`, `meetings`
- **ExportService.swift** (271 lines) · types: `DocumentSnapshot`, `Section`, `Action`, `TranscriptLine`, `ExportService`
  functions: `make`, `withoutTranscript`, `snapshot`, `generatePDFReport`, `renderPDF`, `startNewPage`, `drawSection`, `generateMarkdown`, `generatePlainText`
- **ExportServiceProtocol.swift** (33 lines) · types: `ExportError`, `ExportServiceProtocol`
  functions: `generatePDFReport`, `generateMarkdown`, `generatePlainText`

### `Manent/Services/Integration/` — 2 files, 4 functions

- **RemindersSyncServiceProtocol.swift** (21 lines) · types: `RemindersAuthorizationStatus`, `RemindersSyncServiceProtocol`
  functions: `requestAuthorization`, `syncActionItems`
- **SystemRemindersSyncService.swift** (66 lines) · types: `SystemRemindersSyncService`
  functions: `requestAuthorization`, `syncActionItems`

### `Manent/Services/LocalInbox/` — 2 files, 12 functions

- **LocalInbox.swift** (192 lines) · types: `LocalInboxKind`, `LocalInboxItem`, `LocalInboxMeetingInput`, `LocalInboxTaskInput`, `LocalInboxBuilder`, `LocalInboxReadStore`
  functions: `items`, `markRead`, `markAllRead`, `unreadCount`, `reset`, `remove`
- **LocalRecordingStorage.swift** (72 lines) · types: `LocalRecordingFile`, `LocalRecordingStorage`
  functions: `fileSize`, `totalBytes`, `newestFirst`, `formatted`, `removeAudioFiles`

### `Manent/Services/MeetingRecord/` — 4 files, 39 functions

- **MeetingMinutesContent.swift** (265 lines) · types: `OpenIssueDetector`, `MeetingMinutesContent`, `Person`, `Decision`, `ActionLine`, `Suggestion`
  functions: `isOpenIssue`, `partition`, `explicitOpenIssues`, `collect`, `uniqueTrimmed`, `containsWholePhrase`, `make`, `decisionLine`, `readableSummary`, `clean`
- **MeetingRecordEditor.swift** (244 lines) · types: `MeetingRecordEditError`, `DecisionEdit`, `MeetingRecordEditor`
  functions: `addDecision`, `updateDecision`, `setDecider`, `deleteDecision`, `applyDecisionEdits`, `commitDecisions`, `addAction`, `updateAction`, `setCompleted`, `deleteAction`, `acceptSuggestion`, `discardSuggestion`
- **MeetingRecordStore.swift** (238 lines) · types: `SharedMinutesRecipient`, `SharedMinutesEntry`, `Channel`, `VoiceAssignment`, `MeetingRecordData`, `CodingKeys`, `MeetingRecordFormatting`, `MeetingRecordStore`
  functions: `receivesMinutes`, `decider`, `setDecider`, `removeDecision`, `remapDeciders`, `firstName`, `joinedNames`, `defaultFileURL`, `record`, `update`, `remove`, `eraseAll`, `persist`
- **NotesOnlyMinutes.swift** (216 lines) · types: `NotesOnlyActionDraft`, `NotesOnlyDraft`, `NotesOnlyMinutesError`, `NotesOnlyMinutesBuilder`
  functions: `discussionParagraphs`, `discussionPoints`, `stripMarker`, `save`

### `Manent/Services/MinutesStudio/` — 4 files, 43 functions

- **MinutesDocumentBuilder.swift** (306 lines) · types: `MinutesParticipant`, `MinutesActionLine`, `MinutesMeetingSnapshot`, `MinutesDocument`, `BlockStyle`, `Block`, `MinutesDocumentBuilder`
  functions: `make`, `status`, `confirmedCount`, `absentIDs`, `headerLines`, `dateLine`, `dayMonthYear`, `build`, `block`, `statusFor`
- **MinutesPDFRenderer.swift** (128 lines) · types: `MinutesLetterheadLoader`, `MinutesPDFRenderer`
  functions: `image`, `render`, `drawText`, `writeTemporaryPDF`
- **MinutesStudioModels.swift** (385 lines) · types: `MinutesMeetingType`, `MinutesFormat`, `MinutesSection`, `MinutesAttendanceStatus`, `MinutesBuiltInTemplate`, `MinutesBuiltInLetterhead`, `MinutesStudioConfig`, `MinutesCustomTemplate`, `Kind`, `MinutesCustomLetterhead`, `MinutesStudioLibrary`, `MinutesStudioConfigFile`
  functions: `preferred`, `standard`, `isEnabled`, `setEnabled`, `applyTemplate`
- **MinutesStudioStore.swift** (319 lines) · types: `MinutesStudioError`, `MinutesStudioStore`
  functions: `templateFileURL`, `letterheadFileURL`, `config`, `save`, `remove`, `eraseAll`, `template`, `letterhead`, `templateName`, `letterheadName`, `saveCurrentSetup`, `importTemplatePDF`, `deleteTemplate`, `addLetterhead`, `deleteLetterhead`, `cleanName`, `copyIn`, `appendAndPersist`, `persistLibrary`, `persistConfigs`, `persist`, `readThrowing`, `writeThrowing`

### `Manent/Services/MoM/` — 10 files, 43 functions

- **MoMDocument.swift** (364 lines) · types: `MoMStatusKind`, `MoMDocumentModel`, `PersonRow`, `ActionRow`, `PreviousMinutes`, `SignOff`, `MoMDocumentBuilder`
  functions: `longDate`, `ordinal`, `seriesMeetings`, `build`, `current`
- **MoMEditor.swift** (85 lines) · types: `MoMEditor`, `MoMEditError`
  functions: `edit`, `sign`, `clearSignature`, `dismissMention`, `addMention`
- **MoMModels.swift** (225 lines) · types: `MoMOutcomeKind`, `MoMTopic`, `MoMSuggestedAttendee`, `MoMNextMeetingHint`, `MoMEngineFields`, `MoMTopicResolver`
  functions: `isGenericSpeakerLabel`, `parse`, `parseTopic`, `seconds`, `parseNextMeeting`, `resolve`
- **MoMPDFRenderer.swift** (178 lines) · types: `MoMPDFRenderer`
  functions: `render`, `height`, `attributed`, `ensure`, `text`, `row`, `section`, `outcomeColor`, `writeTemporaryPDF`
- **MoMReference.swift** (24 lines) · types: `MoMReference`
  functions: `initials`, `format`
- **MoMSidecar.swift** (81 lines) · types: `MoMSignedVersion`, `MoMSidecar`, `CodingKeys`
- **MoMSidecarStore.swift** (128 lines) · types: `MoMSidecarStore`
  functions: `defaultFileURL`, `loadIfNeeded`, `requireWritable`, `sidecar`, `update`, `referenceNumber`, `remove`, `eraseAll`, `persist`
- **MoMStyle.swift** (55 lines) · types: `MoMStyle`
- **NextMeetingFormatting.swift** (59 lines) · types: `NextMeetingFormatting`
  functions: `text`, `resolvedDate`, `clockTime`, `cleaned`
- **TextLineDiff.swift** (75 lines) · types: `TextLineDiff`, `Change`, `Hunk`
  functions: `changes`, `hunks`, `lines`

### `Manent/Services/People/` — 7 files, 65 functions

- **ContactsDirectory.swift** (46 lines) · types: `ContactsDirectory`
  functions: `key`, `richness`, `people`, `color`, `cleaned`
- **MeetingAttendance.swift** (148 lines) · types: `MeetingAttendance`, `MeetingAttendanceBook`, `MeetingAttendanceError`
  functions: `status`, `set`, `summary`
- **MeetingPeopleEditor+Corrections.swift** (240 lines) · types: `MeetingPersonOwnership`
  functions: `segments`, `talkTime`, `voiceRow`, `ownership`, `assignmentEffects`, `split`, `removeVoice`, `redactLines`, `reassignWork`, `renameInThisMeeting`, `setReceivesMinutes`, `logChange`
- **MeetingPeopleEditor.swift** (429 lines) · types: `MeetingVoiceRow`, `MeetingPeopleError`, `MeetingPeopleEditor`
  functions: `voices`, `assign`, `rename`, `keepUnknown`, `merge`, `normalizedName`, `sameName`, `optionalText`, `isGenericVoice`, `richness`, `candidates`, `knownSpeaker`, `existingOrNewSpeaker`, `ownerChoices`, `addAttendee`, `addNewAttendee`, `canRemove`, `removeAttendee`, `updatePerson`, `isAbsent`, `setAbsent`, `moveSegments`, `repointActions`, `replaceTranscript`, `speakerForLabel`, `findPerson`, `retireIfUnused`
- **MeetingSpeakerNames.swift** (43 lines) · types: `MeetingSpeakerNames`
  functions: `name`
- **MeetingVoiceChecks.swift** (168 lines) · types: `MeetingVoiceChecks`, `AnsweredByOther`, `Line`, `MeetingReplyDismissals`
  functions: `answeredByOther`, `mentions`, `addressedName`, `vocative`, `suggestedName`, `firstName`, `key`, `isDismissed`, `dismiss`, `restore`, `remove`, `eraseAll`
- **MeetingVoiceSamples.swift** (115 lines) · types: `MeetingVoiceSample`, `MeetingVoiceStats`, `MeetingVoiceSamples`
  functions: `samples`, `stats`, `longest`

### `Manent/Services/Permissions/` — 3 files, 10 functions

- **MockPermissionsService.swift** (44 lines) · types: `MockPermissionsService`
  functions: `status`, `requestPermission`, `requestAllPermissions`, `setStatus`
- **PermissionsServiceProtocol.swift** (30 lines) · types: `PermissionType`, `PermissionStatus`, `PermissionsServiceProtocol`
  functions: `status`, `requestPermission`, `requestAllPermissions`
- **SystemPermissionsService.swift** (150 lines) · types: `SystemPermissionsService`
  functions: `status`, `requestPermission`, `requestAllPermissions`

### `Manent/Services/Persistence/` — 6 files, 31 functions

- **DeletionCoordinator.swift** (502 lines) · types: `DeletionFailure`, `DeletionCoordinatorError`, `DeletionCoordinator`, `Report`, `Journal`, `Operation`
  functions: `deleteMeeting`, `eraseAll`, `resumePendingDeletionIfNeeded`, `makeJournal`, `execute`, `attempt`, `deleteMeetings`, `deleteAllSwiftData`, `verify`, `write`, `enumeratedLoosePrivateFiles`, `regularFiles`, `isOwned`, `uniqueOwned`, `unique`, `deduplicated`
- **ModelContainerFactory.swift** (69 lines) · types: `SchemaV1`, `ManentMigrationPlan`, `ModelContainerFactory`
  functions: `createInMemoryContainer`, `createProductionContainer`
- **ModelContextSaving.swift** (45 lines) · types: `PersistenceLog`, `UserEditSaveFailure`
  functions: `saveLogged`, `saveUserEdit`, `saveFailed`
- **ProtectedJSONFile.swift** (28 lines) · types: `ProtectedJSONFile`
  functions: `write`
- **SettingsMigratedFile.swift** (37 lines) · types: `SettingsMigratedFile`, `Contents`
  functions: `read`, `finishMove`, `remove`
- **UserContentInventory.swift** (107 lines) · types: `SidecarStoreError`, `MeetingSidecarStore`, `UserContentInventory`
  functions: `remove`, `eraseAll`, `live`, `meetingDirectories`, `meetingFiles`

### `Manent/Services/Preferences/` — 7 files, 29 functions

- **HindiScriptPreference.swift** (48 lines) · types: `HindiScriptStyle`, `HindiScriptPreference`
  functions: `current`, `set`, `display`
- **MinutesLanguagePreference.swift** (31 lines) · types: `MinutesLanguage`, `MinutesLanguagePreference`
  functions: `current`, `set`
- **OrganizationProfileStore.swift** (42 lines) · types: `OrganizationDetails`, `OrganizationProfileStore`
  functions: `load`, `save`, `eraseAll`
- **RecordingNoticePreferences.swift** (19 lines) · types: `RecordingNoticePreferences`
  functions: `shouldAsk`, `setSkip`, `key`
- **SignatureStore.swift** (47 lines) · types: `SignatureStore`
  functions: `load`, `save`, `remove`, `eraseAll`
- **VidurPreferences.swift** (197 lines) · types: `VidurAnswerLength`, `VidurSearchScope`, `VidurHistoryEntry`, `VidurPreferences`, `Key`
  functions: `defaultHistoryURL`, `loadHistoryIfNeeded`, `record`, `history`, `clearHistory`, `remove`, `eraseAll`, `persistHistory`, `writeHistory`, `removeHistoryFiles`
- **VoiceMemoryPreferences.swift** (30 lines) · types: `VoiceMemoryPreferences`, `State`
  functions: `state`, `set`, `isOn`

### `Manent/Services/RecordingRecovery/` — 2 files, 35 functions

- **RecordingRecoveryCoordinator.swift** (319 lines) · types: `RecoveredRecordingNotice`, `PendingRecordingRecoveryReason`, `PendingRecordingRecovery`, `RecordingRecoveryReport`, `RecordingRecoveryCoordinator`, `RecordingRecoveryCenter`
  functions: `recoverInterruptedRecordings`, `recoverAsNewMeeting`, `deletePendingRecovery`, `attach`, `fetchMeeting`, `meetingOwns`, `validationCode`, `run`, `recoverPendingAsNew`, `confirmDeletePending`, `presentPendingPrompt`, `dismissPendingPrompt`, `dismissNotice`
- **RecordingTakeJournal.swift** (382 lines) · types: `RecordingTakeState`, `RecordingTakeJournal`, `RecordingRecoveryError`, `RecordingTakeJournalStore`
  functions: `live`, `journalURL`, `relativeAudioPath`, `audioURL`, `createBeforeRecording`, `load`, `loadAll`, `transition`, `updateDurationIfNeeded`, `recordFailure`, `remove`, `removeAll`, `assertDestinationAvailable`, `quarantineInvalidAudio`, `deleteAudioAndJournal`, `inspectExisting`, `decode`, `write`, `createProtectedDirectory`, `canTransition`, `isSafeRelativePath`, `validationCode`

### `Manent/Services/Review/` — 2 files, 19 functions

- **MinutesApproval.swift** (213 lines) · types: `ApprovalChecklistInput`, `ApprovalCheck`, `Kind`, `ApprovalChecklist`, `MinutesApprovalText`, `MinutesApprovalRecord`, `Channel`, `MinutesApprovalStore`
  functions: `make`, `evaluate`, `versionTag`, `defaultURL`, `records`, `add`, `remove`, `eraseAll`, `persist`
- **ReviewStateStore.swift** (178 lines) · types: `ReviewStateRecord`, `ReviewStateStoreError`, `ReviewStateStore`, `Envelope`
  functions: `acknowledgements`, `defaultFileURL`, `record`, `setAcknowledgement`, `finalize`, `bootstrapFinalization`, `remove`, `eraseAll`, `update`, `persist`

### `Manent/Services/Shared/` — 4 files, 5 functions

- **AppInfo.swift** (27 lines) · types: `AppInfo`, `AppLog`, `Brand`
  functions: `string`
- **Data+SHA256.swift** (9 lines)
- **Formatters.swift** (35 lines) · types: `Formatters`
  functions: `bytes`, `timecode`, `clock`, `wholeSeconds`
- **PersistenceKeys.swift** (58 lines) · types: `PersistenceKeys`

### `Manent/Services/Speakers/` — 2 files, 24 functions

- **SpeakerVoiceNaming.swift** (170 lines) · types: `SpeakerVoiceNaming`
  functions: `apply`, `learn`, `match`, `person`, `sameVoices`, `currentUser`, `enrollSamples`, `withoutVoiceEmbeddings`
- **VoiceProfileStore.swift** (197 lines) · types: `MeetingVoiceRecord`, `VoiceProfileStore`, `Snapshot`
  functions: `storeURL`, `defaultFileURL`, `profiles`, `profile`, `learn`, `record`, `setRecord`, `removeMeeting`, `hasMeeting`, `rememberedPersonIDs`, `meetingCount`, `forget`, `forgetAllVoices`, `eraseAll`, `locked`, `persist`

### `Manent/Services/Tasks/` — 5 files, 35 functions

- **ActionCompletionHistory.swift** (124 lines) · types: `ActionCompletionPlace`, `ActionCompletionEvent`, `ActionCompletionHistory`, `ActionCompletion`
  functions: `storeURL`, `events`, `record`, `remove`, `eraseAll`, `load`, `persist`, `set`
- **ActionDraft.swift** (146 lines) · types: `ActionDraft`, `ActionDraftError`, `ActionItemWriter`
  functions: `speaker`, `create`, `apply`
- **ActionListLogic.swift** (159 lines) · types: `ActionOwnerScope`, `ActionSortOrder`, `ActionDueInfo`, `ActionListSections`, `ActionListLogic`
  functions: `normalized`, `isAssignedToLocalUser`, `isWaitingOnOthers`, `apply`, `sorted`, `dueOrder`, `sections`, `dueInfo`, `weekdayDayMonth`, `ownerOptions`, `add`
- **MeetingRepeatService.swift** (49 lines) · types: `MeetingRepeatOption`, `MeetingRepeatService`
  functions: `weeklySubtitle`, `nextOccurrenceDate`, `scheduleNextOccurrence`
- **TaskResponseStore.swift** (130 lines) · types: `TaskResponseKind`, `TaskResponse`, `TaskResponseStore`
  functions: `shareText`, `defaultFileURL`, `response`, `record`, `remove`, `eraseAll`, `load`, `persist`

### `Manent/Services/Transcription/` — 11 files, 123 functions

- **CaptionAudioPipeline.swift** (216 lines) · types: `CaptionAudioSource`, `CaptionAudioRouter`, `CaptionResultSink`, `CaptionAssembler`, `CaptionAudioConverter`
  functions: `attach`, `release`, `detach`, `send`, `finish`, `setAutoCommit`, `updateOpen`, `clearOpen`, `commit`, `notice`, `convert`
- **CaptionLanguageHub.swift** (548 lines) · types: `CaptionLanguageHub`, `Phrase`, `Unit`, `PendingDecision`, `CaptionChannelSink`
  functions: `sink`, `receiveFinal`, `receiveOpen`, `channelEnded`, `finish`, `notice`, `noteLatest`, `trimToFrontier`, `scheduleTick`, `tick`, `drain`, `nextUnit`, `lockDecision`, `isReady`, `firstArrival`, `candidates`, `mixedClause`, `restoreLoanwords`, `emit`, `publishOpen`, `currentOpenCandidates`, `currentPhrase`, `rangesOverlap`, `clearPublishedOpen`, `logMetrics`, `setAutoCommit`, `updateOpen`, `clearOpen`, `commit`, `end`, `deliver`
- **LiveCaptionLanguageArbiter.swift** (234 lines) · types: `CaptionSpeechLanguage`, `LiveCaptionLanguageArbiter`, `Configuration`, `Evidence`, `Decision`
  functions: `reset`, `decide`, `preview`, `resolve`, `evidence`, `tokens`, `averageConfidence`, `englishProbability`
- **LiveCaptionLexicon.swift** (144 lines) · types: `LiveCaptionLexicon`
  functions: `wordSet`, `isDevanagari`, `containsDevanagari`, `containsLatinLetter`, `isTransliteratedEnglish`, `englishSkeleton`, `devanagariSkeleton`
- **LiveCaptionPlanning.swift** (161 lines) · types: `LiveCaptionLanguage`, `LiveCaptionLocalePlan`, `LiveCaptionDualPlan`, `LiveCaptionLocalePlanner`, `LiveCaptionNotice`, `LiveCaptionContext`
  functions: `stored`, `normalized`, `plan`, `dualPlan`, `isEnglish`, `displayName`, `unavailable`, `downloading`, `contextualStrings`, `add`
- **LiveCaptionSession.swift** (364 lines) · types: `LiveCaptionSession`, `Configuration`, `CaptionChannelSetup`, `CaptionChannelInput`, `DualPreparation`, `CaptionAudioStreamHandle`
  functions: `stop`, `registerPump`, `run`, `captionWords`, `prepareDual`, `makeSetup`, `installInBackground`, `runDual`, `runChannel`, `runSFSpeech`, `runModern`, `makeOnDeviceRecognizer`
- **LiveCaptionStitcher.swift** (213 lines) · types: `CaptionWord`, `LiveCaptionStitcher`, `AutoCommitPolicy`
  functions: `shifted`, `words`, `updateOpen`, `clearOpen`, `commit`, `record`, `trimmed`, `splitIndex`, `endsSentence`, `chunk`
- **SFSpeechCaptionEngine.swift** (295 lines) · types: `SFSpeechCaptionEngine`, `Slot`, `RingEntry`
  functions: `run`, `setClock`, `feed`, `makeSlotLocked`, `receive`, `promoteLocked`, `commitLastOpen`, `apply`, `isBenign`, `endAllAudio`, `discardRemainingSlots`
- **SpeechAnalyzerCaptionEngine.swift** (223 lines) · types: `ModernCaptionChoice`, `Kind`, `ModernCaptionResolver`, `SpeechAnalyzerCaptionEngine`
  functions: `resolve`, `installState`, `installAssets`, `run`, `deliver`, `confidence`
- **SpeechTranscriptionService.swift** (192 lines) · types: `SpeechTranscriptionService`
  functions: `requestAuthorization`, `startLiveTranscription`, `stopLiveTranscription`, `transcribeAudioFile`, `resumeOnce`
- **SpeechTranscriptionServiceProtocol.swift** (80 lines) · types: `LiveTranscriptSegment`, `LiveTranscriptChunk`, `SpeechTranscriptionError`, `SpeechTranscriptionServiceProtocol`
  functions: `requestAuthorization`, `startLiveTranscription`, `stopLiveTranscription`, `transcribeAudioFile`

### `Manent/Services/Vidur/` — 13 files, 82 functions

- **AppleIntelligenceAnswerer.swift** (53 lines) · types: `AppleIntelligenceAnswerer`, `AnswerError`
  functions: `answer`, `isNotDiscussed`
- **VidurActions.swift** (349 lines) · types: `VidurPendingAction`, `Kind`, `VidurPendingState`, `VidurPrepared`, `VidurActionResult`, `VidurActions`
  functions: `assistantContext`, `isMine`, `start`, `pendingCompletion`, `prepare`, `defaultMeeting`, `resolveMeeting`, `perform`, `describe`, `recurrence`, `matchSpeaker`, `schedule`, `fetchMeeting`, `addAction`, `complete`, `setImportant`, `startRecording`
- **VidurAnswerService.swift** (169 lines) · types: `VidurSourceTurn`, `VidurSourceMeeting`, `VidurCitation`, `VidurTimecode`, `VidurAnswerKind`, `VidurAnswer`, `VidurAnswerService`
  functions: `make`, `string`, `withNotice`, `isModelInstalled`
- **VidurContextSnippets.swift** (192 lines) · types: `VidurContextSnippet`, `Kind`, `VidurSnippetBuilder`
  functions: `pinned`, `displayName`, `clip`, `dateFormatter`, `dateText`, `minutes`, `add`, `transcript`, `corpus`
- **VidurFastAnswerer.swift** (31 lines) · types: `VidurFastAnswerer`
  functions: `bestSentence`
- **VidurGroundedAnswer.swift** (113 lines) · types: `VidurDeepAnswerSetting`, `VidurGroundingError`, `VidurGroundedAnswerBuilder`, `VidurDeadline`, `Gate`
  functions: `citation`, `build`, `add`, `claim`, `run`
- **VidurGroundedRetriever.swift** (213 lines) · types: `VidurGroundedRetriever`, `SynonymGroup`, `NameIndex`
  functions: `terms`, `key`, `keys`, `retrievalQuery`, `select`, `take`
- **VidurLatencyProbe.swift** (40 lines) · types: `VidurLatencyProbe`
  functions: `tierName`, `elapsedMs`, `observe`
- **VidurRecordAdapter.swift** (45 lines) · types: `VidurRecordAdapter`
  functions: `records`, `turns`, `record`, `line`
- **VidurStructuredAnswerer.swift** (205 lines) · types: `VidurFactLine`, `VidurTaskFact`, `VidurMeetingFacts`, `VidurStructuredAnswerer`
  functions: `make`, `checkpointTurn`, `line`, `merged`, `cleanAgendaLine`, `locate`, `parseEvidence`, `durationText`
- **VidurTieredAnswerService.swift** (386 lines) · types: `VidurTieredAnswerService`, `Services`, `Searched`
  functions: `use`, `isModelInstalled`, `prewarm`, `stream`, `run`, `search`, `look`, `decorated`, `rephrased`, `rephraseIsFast`, `answerLanguage`, `ragRetrieval`, `liveRefine`, `ragRefine`, `allowsTaskWord`, `liveRephrase`, `appleRefine`
- **VidurTieredTypes.swift** (174 lines) · types: `VidurAnswerStage`, `VidurAnswerTier`, `VidurAnswerUpdate`, `VidurWiderScope`, `Kind`, `VidurTieredRequest`, `VidurRefineInput`, `VidurRephraseInput`, `VidurTieredHooks`, `VidurStreamGate`
  functions: `withScopeNote`, `shouldEmit`
- **VidurTransliteration.swift** (67 lines) · types: `VidurTransliteration`
  functions: `skeleton`, `push`, `isDevanagari`

### `Manent/ViewModels/` — 9 files, 155 functions

- **ActionItemsViewModel.swift** (446 lines) · types: `ActionItemFilterScope`, `ActionItemGrouping`, `SheetMode`, `ActionItemGroupSection`, `ActionItemsViewModel`
  functions: `isWaitingOnOthers`, `availableMeetings`, `createAction`, `presentCreateSheet`, `fetchActionItems`, `loadActionItems`, `toggleCompletion`, `hasStrikethrough`, `badgeColorHex`, `assigneeDisplayName`, `formatDueDate`, `isOverdue`, `dueDateBadgeColorHex`, `openCreateSheet`, `openEditSheet`, `saveActionItem`, `syncAllToAppleReminders`, `deleteActionItem`, `setModelContext`, `cancelSheet`, `destinationForTask`, `syncToAppleReminders`, `setFilterScope`, `setGrouping`, `bulkComplete`
- **HomeViewModel.swift** (399 lines) · types: `MeetingBadgeConfig`, `HomeViewModel`
  functions: `setModelContext`, `fetchMeetings`, `partitionMeetings`, `addMeeting`, `recencyDate`, `savedRecordingDate`, `setFilter`, `setSearchText`, `clearFiltersAndSearch`, `toggleFavorite`, `starColorToken`, `requestDeleteConfirmation`, `cancelDeleteConfirmation`, `confirmDelete`, `deleteMeeting`, `moveMeetingToFolder`, `moveMeeting`, `addTag`, `removeTag`, `meetings`, `transitionStatus`, `formatMeetingDuration`, `generateSharePayload`, `badgeConfiguration`, `beginSwipeGesture`, `cancelSwipeGesture`
- **LiveRecordingViewModel.swift** (542 lines) · types: `LiveRecordingViewModel`
  functions: `startSession`, `prepareSession`, `leaveSession`, `startRecording`, `waitUntilRecordingStarted`, `simulateTimerTick`, `updateWaveformLevels`, `simulateAudioPowerUpdate`, `updateMeetingTitle`, `simulateSpeechChunk`, `receiveLiveTranscriptChunk`, `pauseSession`, `pause`, `pauseRecording`, `resumeSession`, `resume`, `resumeRecording`, `receiveInterruption`, `handleAudioSessionInterruption`
- **MeetingDetailViewModel.swift** (254 lines) · types: `MeetingDetailViewModel`
  functions: `prepareAudio`, `renameMeeting`, `generateCopyableSummaryText`, `formattedMinutes`, `add`, `syncReviewedTasksToReminders`, `deleteMeeting`
- **MeetingSetupViewModel.swift** (218 lines) · types: `MeetingSetupViewModel`
  functions: `use`, `setModelContext`, `populateDefaultTemplates`, `presentSheet`, `dismissSheet`, `selectSetupOption`
- **OnboardingViewModel.swift** (235 lines) · types: `OnboardingViewModel`, `OnboardingStage`, `OnboardingSlide`
  functions: `continueLocally`, `advanceSlide`, `regressSlide`, `skipCarousel`, `saveProfileAndContinue`, `skipProfileSetup`, `startVoiceBaselineRecording`, `stopVoiceBaselineRecording`, `skipVoiceBaseline`, `permissionStatus`, `isPermissionGranted`, `refreshPermissions`, `requestPermission`, `requestAllPermissions`, `completeOnboarding`
- **ProcessingPipelineViewModel.swift** (390 lines) · types: `ModelDownloadProgress`, `ModelDownloadProgressAccumulator`, `PipelineStatus`, `StageExecutionState`, `PipelineStep`, `ProcessingStage`, `ProcessingPipelineViewModel`
  functions: `initialProgress`, `update`, `makeProgress`, `friendlyName`, `preparePipeline`, `startPipeline`, `prepareSpeakerReview`, `prepareForProduction`, `refreshAnalysisState`, `missingOfflineModels`, `modelStorageCapacity`, `downloadAndContinueModels`, `markModelDownloadPaused`, `applyModelDownloadProgress`, `updateOfflineStage`, `runOfflinePipeline`
- **SearchViewModel.swift** (455 lines) · types: `SearchResultCategory`, `SearchResultItem`, `SearchPresentedScope`, `SearchSuggestion`, `MeetingSearchHit`, `SearchViewModel`
  functions: `setModelContext`, `indexMeetings`, `activateSuggestion`, `setPresentedScope`, `setScope`, `destination`, `performSearch`, `search`, `suggestionMatches`, `formatSnippet`, `actionDetail`, `calculateHighlight`, `clearSearch`, `clearHistory`, `clearRecentSearches`
- **SettingsViewModel.swift** (342 lines) · types: `ThemeMode`, `ColorSchemePreference`, `LanguageOption`, `SavedRecordingLanguage`, `SettingsViewModel`
  functions: `loadSavedPreferences`, `setThemeMode`, `setHighContrastEnabled`, `setAudioQuality`, `toggleNoiseSuppression`, `setSpeechLanguageLocale`, `setSavedRecordingLanguage`, `toggleOnDeviceRecognition`, `recalculateStorageUsage`, `setSimulatedCacheSize`, `clearTemporaryCache`, `toggleICloudSync`, `resetToDefaults`, `clampedFontScale`, `calculateContrastRatio`, `notifyRecordingSessionActive`, `loadUserProfile`, `saveUserProfile`

### `Manent/ViewModels/LiveRecording/` — 3 files, 27 functions

- **LiveRecordingModels.swift** (129 lines) · types: `LiveTranscriptSegmentItem`, `NoteItem`, `BookmarkItem`, `SpeakerItem`, `PhotoAttachmentItem`, `LiveCaptureItem`, `Kind`, `InterruptionType`, `RecordingMeetingSaving`, `RecordingSaveError`
  functions: `saveRecording`
- **LiveRecordingViewModel+Captures.swift** (149 lines)
  functions: `openNoteDock`, `saveNote`, `addLiveNote`, `addBookmark`, `resetBookmarkHighlight`, `switchSpeaker`, `clearActiveSpeaker`, `addNewSpeaker`, `attachPhoto`, `captureWhiteboardPhoto`, `updateCapture`, `deleteCapture`, `handleCameraPermissionDenied`
- **LiveRecordingViewModel+Finish.swift** (261 lines)
  functions: `isDurationUnderThreshold`, `requestStop`, `shortRecordingTitle`, `stopSession`, `finishSession`, `retrySave`, `persistStoppedRecording`, `markOwnershipPersistedAndClearJournal`, `canonicalValidationCode`, `syncMetrics`, `requestDiscard`, `cancelDiscard`, `confirmDiscard`

### `Manent/ViewModels/MeetingDetail/` — 3 files, 18 functions

- **MeetingDetailModels.swift** (69 lines) · types: `MeetingDetailAction`, `ExportFormat`, `AICitation`, `AIAnswerResponse`, `EmailDraft`
- **MeetingDetailViewModel+ExportAndAI.swift** (94 lines)
  functions: `exportPDF`, `exportMarkdown`, `exportPlainText`, `canSubmitAIQuery`, `submitAIQuery`, `cancelQuestion`, `askAI`, `seekToCitation`, `formatTimestamp`, `generateEmailDraft`
- **MeetingDetailViewModel+Playback.swift** (73 lines)
  functions: `updatePlaybackTime`, `handleAudioPlaybackDidFinish`, `tapToSeek`, `seek`, `togglePlayPause`, `startPlayback`, `refreshPlaybackPosition`, `stopPlayback`

### `Manent/ViewModels/MeetingSetup/` — 4 files, 34 functions

- **MeetingSetupModels.swift** (162 lines) · types: `SetupOption`, `MeetingPrepVariant`, `SetupWorkflow`, `MeetingTemplateType`, `AudioImportError`, `MeetingValidationError`, `MeetingTemplate`, `MeetingSetupError`
- **MeetingSetupViewModel+Participants.swift** (183 lines)
  functions: `selectTemplate`, `applyTemplate`, `attemptTemplateSwitch`, `confirmTemplateSwitch`, `cancelTemplateSwitch`, `applyCustomTemplate`, `resetTemplateSelection`, `addParticipant`, `removeParticipant`, `updateParticipantRole`, `selectFolder`, `detachFolder`, `addTag`, `removeTag`, `createTag`
- **MeetingSetupViewModel+Persistence.swift** (271 lines)
  functions: `saveScheduledMeeting`, `quickStartMeeting`, `isExtensionSupported`, `setSimulatedAudioDuration`, `importAudioFile`
- **MeetingSetupViewModel+Preparation.swift** (118 lines)
  functions: `captureDraftBaseline`, `prepareForEditing`, `setFollowsUp`, `setStart`, `effectiveAgendaForSave`, `finalizePreparation`

### `Manent/Views/ActionItems/` — 7 files, 21 functions

- **ActionCompletionConfirmation.swift** (146 lines) · types: `ActionCompletionRequest`, `ActionCompletionConfirmation`
  functions: `toggle`, `body`, `title`, `message`, `confirm`, `undo`, `showUndo`, `undoBar`, `confirmsActionCompletion`
- **ActionItemsConsoleView.swift** (258 lines) · types: `ActionItemsConsoleView`
  functions: `taskDetail`, `handleToggle`
- **ActionTaskDetailView.swift** (353 lines) · types: `ActionTaskDetailView`
  functions: `meetingCard`, `save`, `remove`
- **NewActionSheet.swift** (71 lines) · types: `NewActionSheet`
  functions: `save`
- **RepeatMeetingSheet.swift** (93 lines) · types: `RepeatMeetingSheet`
  functions: `confirm`
- **SendReminderSheet.swift** (140 lines) · types: `ReminderChannel`, `SendReminderSheet`
  functions: `url`, `defaultMessage`, `send`
- **TaskAssignmentResponseView.swift** (181 lines) · types: `TaskAssignmentResponseView`, `Step`
  functions: `heading`, `record`

### `Manent/Views/ActionItems/Components/` — 3 files, 6 functions

- **ActionFormComponents.swift** (317 lines) · types: `ActionFormCard`, `ActionDuePill`, `ActionDuePopover`, `ActionOwnerMenu`, `ActionMeetingMenu`, `ActionDraftForm`, `ActionSectionLabel`, `ActionNotesCard`
  functions: `display`, `addPerson`
- **ActionsListSectionView.swift** (113 lines) · types: `ActionsListSectionView`, `ActionsListRow`
  functions: `dueLabel`
- **ActionsWeekSummary.swift** (159 lines) · types: `ActionTimeBucket`, `ActionWeekSummary`, `ActionsWeekSummaryCard`, `ProfileToolbarButton`
  functions: `make`, `add`

### `Manent/Views/Detail/` — 2 files, 15 functions

- **MeetingDetailContainerView.swift** (99 lines) · types: `MeetingDetailContainerView`
  functions: `loadReviewState`, `destination`
- **MeetingDetailView.swift** (639 lines) · types: `MeetingDetailView`, `DetailSheet`, `TranscriptRoute`, `ReprocessMinutesFeedback`
  functions: `sharedPeopleCount`, `correctedText`, `sheetContent`, `sheetDismissed`, `openTranscript`, `reprocessMinutes`, `requestShare`, `shareFromFormalMinutes`, `startExternalShare`, `momDocument`, `beginFollowUp`, `keepMinutesPrivate`, `body`

### `Manent/Views/Detail/Components/` — 3 files, 1 functions

- **MeetingDetailSheetsModifier.swift** (58 lines) · types: `MeetingDetailSheetsModifier`
  functions: `body`
- **MeetingExportSheet.swift** (84 lines) · types: `MeetingExportSheet`
- **SpeakerReassignSheet.swift** (57 lines) · types: `SpeakerReassignSheet`

### `Manent/Views/Detail/MoM/` — 7 files, 37 functions

- **MoMComponents.swift** (216 lines) · types: `MoMSectionTitle`, `MoMCaption`, `MoMCard`, `MoMStatusPill`, `MoMAvatar`, `MoMPersonRowView`, `MoMOutcomeBox`, `MoMTopicCard`, `MoMActionTable`
- **MoMDocumentScreen.swift** (563 lines) · types: `MoMDocumentScreen`
  functions: `header`, `formatMenu`, `detailCard`, `detailRow`, `personDetailRow`, `colorHex`, `chips`, `attendance`, `personGroup`, `mentions`, `previous`, `agenda`, `actions`, `simpleSection`, `nextMeeting`, `signOff`, `signatureArea`, `play`, `open`, `setStyle`, `toggle`, `addMention`, `dismissMention`, `sign`, `removeSignature`, `ensureReference`
- **MoMEditMinutesSheet.swift** (250 lines) · types: `MoMTopicEditor`, `MoMAttendanceChoice`, `MoMEditMinutesSheet`
  functions: `choiceBinding`, `load`, `save`
- **MoMPDFPreviewView.swift** (81 lines) · types: `MoMPDFKitView`, `MoMPDFPreviewView`
  functions: `makeUIView`, `updateUIView`, `render`, `printPDF`
- **MoMPersonPage.swift** (214 lines) · types: `MoMPersonPage`
- **MoMSignatureSheet.swift** (89 lines) · types: `MoMSignatureCanvas`, `MoMSignatureSheet`
  functions: `makeUIView`, `updateUIView`, `save`
- **MoMVersionViews.swift** (169 lines) · types: `MoMVersionHistoryScreen`, `MoMSignedVersionScreen`, `MoMVersionCompareScreen`
  functions: `versionRow`

### `Manent/Views/Detail/People/` — 11 files, 38 functions

- **MeetingAddPersonSheet.swift** (178 lines) · types: `MeetingAddPersonSheet`, `MeetingPersonForm`
  functions: `candidateRow`, `detail`, `add`, `save`
- **MeetingPeopleComponents.swift** (222 lines) · types: `MeetingPersonRow`, `PeopleCard`, `PeopleRowDivider`, `PeopleSectionTitle`, `PeopleActionRow`, `PeopleClipRow`, `MeetingPeopleDirectory`, `Person`
  functions: `roleTitle`, `voiceSummary`
- **MeetingPeopleScreen.swift** (246 lines) · types: `MeetingPeopleScreen`
  functions: `unnamedBanner`, `replyBanner`, `replyRow`, `group`, `personRow`
- **MeetingPersonNameScreen.swift** (101 lines) · types: `MeetingPersonNameScreen`
  functions: `scopeRow`, `save`
- **MeetingPersonScreen.swift** (286 lines) · types: `MeetingPersonScreen`
  functions: `detailRow`, `attendanceButton`, `requestRemoval`, `remove`, `setRole`, `saveEmail`, `run`
- **MeetingPersonSheets.swift** (200 lines) · types: `MeetingReassignWorkSheet`, `MeetingNewPersonSheet`
  functions: `reassign`, `field`, `pickerRow`, `save`
- **MeetingVoiceMergeScreen.swift** (103 lines) · types: `MeetingVoiceMergeScreen`
  functions: `name`, `targetRow`, `merge`
- **MeetingVoiceSheet.swift** (287 lines) · types: `MeetingVoiceSheet`, `Fix`, `PeopleActionLabel`
  functions: `assign`, `removeVoice`, `close`, `run`
- **MeetingVoiceSplitScreen.swift** (146 lines) · types: `MeetingVoiceSplitScreen`
  functions: `toggle`, `split`
- **MeetingVoiceViews.swift** (84 lines) · types: `MeetingVoiceCard`, `MeetingVoiceSampleRow`
- **VoiceSamplePlayer.swift** (73 lines) · types: `VoiceSamplePlayer`
  functions: `isPlaying`, `toggle`, `stop`, `preparedPlayer`, `watchEnd`

### `Manent/Views/Detail/Prepare/` — 2 files, 32 functions

- **PrepareMeetingSupport.swift** (132 lines) · types: `PrepareMeetingFormat`, `PrepareGlassIcon`, `PrepareSectionHeader`, `PrepareAvatarStack`
  functions: `subtitle`, `dayText`, `timeRange`, `agendaItems`, `due`, `peopleSummary`
- **ScheduledMeetingDetailView.swift** (673 lines) · types: `ScheduledMeetingDetailView`, `PageNotice`
  functions: `content`, `page`, `pageWithSheets`, `header`, `moreMenu`, `titleBlock`, `repeatPill`, `importantPill`, `followUpPill`, `agendaSection`, `openActions`, `openFromLastTimeSection`, `openActionRow`, `toggle`, `peopleSection`, `checkLabel`, `dismissKeyboard`, `loadDraftIfNeeded`, `apply`, `leave`, `autosaveOnLeave`, `startRecording`, `addToCalendar`, `openInCalendar`, `duplicate`, `deleteMeeting`

### `Manent/Views/Detail/Record/` — 14 files, 78 functions

- **EditSavedMinutesSheet.swift** (185 lines) · types: `EditSavedMinutesSheet`, `EditableDecision`
  functions: `personRow`, `decisionField`, `decider`, `save`
- **ImprovingMinutesLine.swift** (50 lines) · types: `DraftMinutesState`, `ImprovingMinutesLine`
  functions: `isImproving`
- **MeetingActionEditSheet.swift** (167 lines) · types: `MeetingActionEditSheet`
  functions: `save`, `remove`
- **MeetingActionViews.swift** (219 lines) · types: `ActionEditTarget`, `MeetingActionContext`, `MeetingActionsList`
  functions: `line`, `page`, `sectionHeader`, `ownerColor`, `isDueSoon`, `dueText`, `actionRow`, `toggle`
- **MeetingDecisionViews.swift** (323 lines) · types: `MeetingDecisionDetail`, `MeetingDecisionEditSheet`
  functions: `dayText`, `evidenceSection`, `deciderSection`, `historySection`, `setDecider`, `save`, `remove`
- **MeetingDecisionsList.swift** (134 lines) · types: `MeetingDecisionsList`
  functions: `addButton`, `decidedLine`, `row`
- **MeetingDetailsSheet.swift** (64 lines) · types: `MeetingDetailsSheet`
- **MeetingMinutesView.swift** (326 lines) · types: `MeetingMinutesView`, `BulletDot`, `SuggestedTaskRow`
  functions: `section`, `summarySection`, `agendaSection`, `peopleSection`, `personRow`, `discussionSection`, `openIssuesSection`, `decisionsSection`, `nextMeetingSection`, `nextMeetingText`, `quotes`, `pointRow`, `togglePlay`, `pending`, `accept`, `discard`
- **MeetingRecordComponents.swift** (245 lines) · types: `RecordAvatar`, `RecordChip`, `RecordDecisionStatus`, `EvidenceMoment`, `MeetingEvidence`, `RecordPlayback`, `EvidenceQuoteRow`
  functions: `recordCard`, `recordCardBackground`, `initials`, `clock`, `normalized`, `discussion`, `decision`, `openIssue`, `moments`, `firstTime`, `why`, `status`, `toggle`, `recordErrorAlert`
- **MeetingRecordHeader.swift** (292 lines) · types: `MeetingRecordStatus`, `RecordSection`, `MeetingRecordHeader`, `MeetingPeopleRow`, `RecordNoticeBanner`
  functions: `label`, `metaLine`
- **MeetingTaskReviewViews.swift** (120 lines) · types: `MeetingTaskReviewView`, `SuggestedTaskEditor`
  functions: `save`
- **MinutesReviewChecklistView.swift** (199 lines) · types: `MinutesReviewChecklistView`
  functions: `checklistRow`, `openTitle`, `open`, `acknowledgement`, `acknowledgementTitle`, `setAcknowledgement`, `finalize`
- **SeriesComparisonView.swift** (251 lines) · types: `SeriesComparisonView`, `SeriesChangesView`
  functions: `pickerRow`, `applyDefaults`, `compare`, `dateText`, `openLatest`, `chip`, `card`, `group`
- **SuggestedActionCard.swift** (115 lines) · types: `SuggestedActionCard`
  functions: `pending`, `accept`, `discard`

### `Manent/Views/Detail/Share/` — 10 files, 46 functions

- **MinutesApprovalView.swift** (205 lines) · types: `MinutesApprovalView`
  functions: `submit`, `recordSent`
- **MinutesBeforeShareSheet.swift** (166 lines) · types: `MinutesShareCheck`, `Kind`, `MinutesBeforeShareSheet`
  functions: `checks`, `checkRow`, `askEmail`, `saveEmail`, `share`
- **MinutesCelebrationView.swift** (118 lines) · types: `MinutesSentStage`, `MinutesCelebrationView`, `MinutesAvatarBubble`, `MinutesCheckShape`
  functions: `path`
- **MinutesCorrectionSheet.swift** (118 lines) · types: `MinutesCorrectionSheet`, `MinutesCorrection`
  functions: `preface`, `apply`
- **MinutesSendSheet.swift** (404 lines) · types: `MinutesSharePackage`, `MinutesSendSheet`, `MinutesPDFFullScreenView`
  functions: `recipientRow`, `loadPackage`, `loadThumbnail`, `send`, `mailFinished`, `activityFinished`, `printPDF`
- **MinutesSentFixtureView.swift** (46 lines) · types: `MinutesSentFixtureView`
  functions: `prepare`
- **MinutesSentView.swift** (145 lines) · types: `MinutesSentView`, `MeetingRecordInitials`
  functions: `runTimeline`, `announce`, `planNextMeeting`, `initials`
- **MinutesShareFlow.swift** (256 lines) · types: `MinutesShareRequest`, `MinutesShareFlowModifier`, `MinutesShareFormat`, `MinutesShareAttachment`, `MinutesShareFormatError`
  functions: `body`, `begin`, `beginExternal`, `makePackage`, `completeFromSheet`, `handle`, `finish`, `shareSheetDidDismiss`, `presentSentIfPending`, `safeName`
- **MinutesShareOutcome.swift** (166 lines) · types: `MinutesShareOutcome`, `MinutesSentState`, `MinutesSendPlan`, `MinutesFollowUpDraft`
  functions: `fromMail`, `fromActivity`, `make`, `sentMessage`, `nameList`, `sendSheetNotice`, `candidates`, `defaultSelection`, `buttonTitle`, `accessibilityLabel`, `disabledReason`
- **SharedMinutesViews.swift** (165 lines) · types: `OpenSharedMinutesView`, `SharedMinutesView`, `Block`
  functions: `field`, `menuTitle`

### `Manent/Views/Detail/Transcript/` — 7 files, 50 functions

- **MeetingTranscriptScreen.swift** (579 lines) · types: `MeetingTranscriptScreen`, `TranscriptRevision`, `TranscriptCardView`
  functions: `circleButton`, `toggleSearch`, `transcriptList`, `cardRow`, `isUnclear`, `unclearBanner`, `emptyState`, `rebuildCards`, `refreshProcessing`, `configureAudio`, `loadAudio`, `speaker`, `availableSpeakers`, `correction`, `saveEdits`, `reassign`, `persist`
- **PlaybackRate.swift** (20 lines) · types: `PlaybackRate`
  functions: `rateLabel`, `nextRate`
- **TranscriptAudioController.swift** (195 lines) · types: `TranscriptAudioController`
  functions: `load`, `unload`, `toggle`, `play`, `pause`, `seek`, `skip`, `cycleRate`, `startTimer`, `stopTimer`, `sync`, `activateSession`, `restoreSession`, `audioPlayerDidFinishPlaying`, `finished`
- **TranscriptCardEditSheet.swift** (78 lines) · types: `TranscriptCardEditSheet`
  functions: `binding`
- **TranscriptCards.swift** (181 lines) · types: `TranscriptCardLine`, `TranscriptCard`, `TranscriptClock`, `TranscriptCardBuilder`, `TranscriptSegmentRef`, `TranscriptUsage`
  functions: `text`, `spoken`, `build`, `flush`, `activeCardID`, `usedSegmentIDs`, `isCited`, `evidenceTurnIDs`, `add`, `root`
- **TranscriptPlayerBar.swift** (123 lines) · types: `TranscriptPlayerBar`, `TranscriptAudioUnavailableBar`
- **TranscriptSearch.swift** (38 lines) · types: `TranscriptSearch`
  functions: `isActive`, `matches`, `matchingLineCount`, `highlighted`

### `Manent/Views/Diagnostics/` — 4 files, 31 functions

- **EvaluationRunView.swift** (39 lines) · types: `EvaluationRunView`
  functions: `start`
- **HindiPipelineSmokeView.swift** (346 lines) · types: `HindiScriptLine`, `HindiSmokeDialogue`, `HindiPipelineSmokeView`, `HindiSmokeReport`, `CapturedSpeech`, `SpeechCaptureStore`, `HindiSpeechFixture`
  functions: `start`, `line`, `hasDevanagari`, `emit`, `append`, `finish`, `render`, `pickVoices`, `capture`, `bufferCallback`, `samples`, `resample`, `write`
- **OfflineBenchmarkView.swift** (635 lines) · types: `OfflineBenchmarkView`, `ReplayMeasurement`, `OfflineBenchmarkResultsView`, `CaptionReplayScore`
  functions: `recordingKey`, `selectRecording`, `replayResult`, `compareCaptionEngines`, `runNemotronReplay`, `replayNemotron`, `runAppleReplay`, `replayApple`, `measureReplay`, `refresh`, `begin`, `install`, `run`, `evidence`, `time`, `compare`, `words`
- **OfflinePipelineSmokeView.swift** (117 lines) · types: `OfflinePipelineSmokeView`

### `Manent/Views/Home/` — 4 files, 17 functions

- **AllMeetingsView.swift** (125 lines) · types: `AllMeetingsView`, `Scope`
  functions: `filtered`, `row`, `detail`
- **HomeCards.swift** (344 lines) · types: `HomeSectionHeader`, `UpNextMeetingCard`, `WeekMeetingCard`, `RecentMeetingsCard`, `HomeDateTile`, `HomeAvatarStack`, `UpNextBackground`, `CreateMenuLabel`, `GlassCircleButtonStyle`
  functions: `body`
- **HomeDashboardView.swift** (337 lines) · types: `HomeDashboardView`
  functions: `startQuickMeeting`, `thisWeekMeetings`, `openMeeting`, `recentLine`, `recentSubtitle`, `recentStatusColor`, `seriesSubtitle`
- **RecentMeetingPresenter.swift** (109 lines) · types: `RecentMeetingTone`, `RecentMeetingLine`, `RecentMeetingPresenter`, `StatusPart`
  functions: `title`, `line`, `durationText`, `statusPart`, `processingPart`, `completedPart`

### `Manent/Views/MinutesStudio/` — 5 files, 19 functions

- **MinutesAttendanceViews.swift** (124 lines) · types: `MinutesAttendanceView`, `MinutesAttendanceStatusView`, `MinutesContentsView`
- **MinutesDocumentPreviewView.swift** (143 lines) · types: `MinutesDocumentCardView`, `MinutesDocumentPreviewView`, `RenderKey`
- **MinutesStudioModel.swift** (243 lines) · types: `MinutesStudioModel`, `MinutesAlertCenter`, `MinutesAlertsModifier`
  functions: `status`, `letterheadImage`, `update`, `selectMeetingType`, `selectTemplate`, `selectCustomTemplate`, `selectFormat`, `selectLetterhead`, `setSection`, `moveSections`, `setAttendance`, `deleteCustomTemplate`, `deleteCustomLetterhead`, `showNotice`, `showError`, `body`, `minutesAlerts`
- **MinutesStudioPages.swift** (288 lines) · types: `MinutesMeetingTypeView`, `MinutesTemplatesView`, `MinutesFormatView`, `MinutesLetterheadView`
  functions: `importPhoto`
- **MinutesStudioView.swift** (145 lines) · types: `MinutesStudioRoute`, `MinutesStudioView`, `MinutesValueRow`, `MinutesChoiceRow`
  functions: `destination`

### `Manent/Views/Navigation/` — 4 files, 5 functions

- **MainTabView.swift** (84 lines) · types: `MainTabView`
  functions: `destinationView`
- **RootAlertModifier.swift** (34 lines) · types: `RootAlertModifier`
  functions: `body`
- **RootSheetViews.swift** (46 lines) · types: `RootAskAISheet`
- **RootView.swift** (161 lines) · types: `RootView`
  functions: `recoveredMessage`, `openRecovered`, `sheetDestination`

### `Manent/Views/Onboarding/` — 5 files, 3 functions

- **OnboardingContainerView.swift** (77 lines) · types: `OnboardingContainerView`
- **OnboardingWelcomeView.swift** (154 lines) · types: `OnboardingWelcomeView`
  functions: `advance`, `changePage`
- **PermissionsPrimerView.swift** (104 lines) · types: `PermissionsPrimerView`
  functions: `openSettings`
- **ProfileSetupView.swift** (94 lines) · types: `ProfileSetupView`
- **WelcomeAndSignInView.swift** (63 lines) · types: `WelcomeAndSignInView`

### `Manent/Views/Onboarding/Components/` — 5 files, 0 functions

- **CarouselIndicatorView.swift** (27 lines) · types: `CarouselIndicatorView`
- **ColorPresetChip.swift** (36 lines) · types: `ColorPresetChip`
- **OnboardingIllustrations.swift** (309 lines) · types: `OnboardingPalette`, `OnboardingMotion`, `OnboardingIllustrationCanvas`, `Backdrop`, `RecordingWaveformIllustration`, `MinutesDocumentIllustration`, `Phase`, `VidurConversationIllustration`
- **PermissionRowView.swift** (93 lines) · types: `PermissionRowView`
- **PrivacyGuaranteeCard.swift** (29 lines) · types: `PrivacyGuaranteeCard`

### `Manent/Views/Recording/` — 15 files, 65 functions

- **LiveCapturesPanel.swift** (252 lines) · types: `LiveCapturesPanel`, `LiveCaptureTime`, `LiveCaptureImageLoader`, `LiveCaptureThumbnail`, `LiveCapturePhotoViewer`
  functions: `photoTile`, `noteRow`, `beginEditing`, `format`, `load`
- **LiveCardTabSwitcher.swift** (74 lines) · types: `LiveCardTab`, `LiveCardTabSwitcher`
  functions: `segment`
- **LiveMediaCaptureSheet.swift** (178 lines) · types: `LiveMediaCaptureSheet`, `MeetingCameraPicker`, `Coordinator`
  functions: `setPhoto`, `launchCamera`, `formattedTimecode`, `makeCoordinator`, `makeUIViewController`, `updateUIViewController`, `imagePickerController`, `imagePickerControllerDidCancel`
- **LiveNoteComposeBar.swift** (72 lines) · types: `LiveNoteComposeBar`
  functions: `placeholder`, `save`
- **LiveRecordingBackdrop.swift** (67 lines) · types: `LiveRecordingBackdrop`
  functions: `glow`, `updateAnimation`
- **LiveRecordingView.swift** (582 lines) · types: `LiveRecordingView`
  functions: `liveTranscriptCard`, `captureTool`, `updateIdleTimer`, `holdScreenAwake`, `releaseScreenWake`, `beginRecording`, `handleStop`, `retrySave`, `proceedToProcessing`, `showMeetingDetail`, `fetchMeeting`, `discardIfEmpty`, `leaveWithoutRecording`, `retryRecording`, `importRecording`
- **LiveTranscriptFeedView.swift** (174 lines) · types: `LiveTranscriptFeedView`
  functions: `segmentRow`, `bookmarkRow`, `jumpToLiveButton`, `requestScroll`, `scrollToBottom`, `timecode`
- **MicrophonePermissionView.swift** (54 lines) · types: `MicrophonePermissionView`
- **MicrophoneUnavailableView.swift** (109 lines) · types: `MicrophoneUnavailableView`
  functions: `optionRow`
- **NameSpeakersView.swift** (359 lines) · types: `NameSpeakerSuggestion`, `NameSpeakersView`, `SameNameRequest`
  functions: `parse`, `finish`, `voiceCard`, `chips`, `chip`, `voiceMenu`, `requestAssign`, `assign`, `sharedName`, `voiceMatch`, `likelyPerson`, `matchedByVoice`, `displayName`, `run`
- **NotesOnlyView.swift** (265 lines) · types: `NotesOnlyView`, `DecisionLine`, `NotesOnlyActionSheet`
  functions: `removeButton`, `section`, `removeDecision`, `actionDetail`, `save`
- **RecordingNoticeSheet.swift** (124 lines) · types: `RecordingNoticeSheet`, `RecordingNoticeSpeaker`
  functions: `choiceRow`, `speak`, `speechSynthesizer`, `finish`
- **RecordingNoticesModifier.swift** (168 lines) · types: `RecordingNoticesModifier`, `RecordingNoticeBanner`
  functions: `body`
- **WaveformBarView.swift** (39 lines) · types: `WaveformBarView`
- **WaveformVisualizerView.swift** (48 lines) · types: `WaveformVisualizerView`

### `Manent/Views/Recording/Processing/` — 3 files, 21 functions

- **MeetingProcessingView+Actions.swift** (263 lines)
  functions: `formattedBytes`, `recoveryButton`, `saveMeetingTitle`, `queueAnalysis`, `startAutomaticallyIfEligible`, `requestDownload`, `isNetworkInterruption`, `refreshStorageCapacity`, `start`, `runAnalysis`, `downloadMissingModels`, `reportRunFailure`
- **MeetingProcessingView.swift** (707 lines) · types: `ProcessingStageState`, `ProcessingStageRow`, `MeetingProcessingView`
  functions: `subtitle`, `panel`, `progressRing`, `failurePanel`, `runningHeader`, `stageState`, `stageDetail`, `nextRow`
- **MeetingSeriesMenu.swift** (58 lines) · types: `MeetingSeriesMenu`
  functions: `saveSeries`

### `Manent/Views/Search/` — 1 files, 4 functions

- **SearchConsoleView.swift** (201 lines) · types: `SearchConsoleView`
  functions: `takePendingQuery`, `domainSuggestionRow`, `suggestionRow`, `suggestionLabel`

### `Manent/Views/Search/Components/` — 1 files, 6 functions

- **SearchResultSectionsView.swift** (141 lines) · types: `SearchPresentedScopeBar`, `SearchResultSectionsView`
  functions: `card`, `rowChrome`, `meetingRow`, `transcriptRow`, `actionRow`, `clock`

### `Manent/Views/Settings/` — 19 files, 66 functions

- **AboutAndLicensesView.swift** (91 lines) · types: `AboutAndLicensesView`, `Component`
- **ContactsDirectoryView.swift** (171 lines) · types: `ContactsDirectoryView`, `ContactDraft`, `ContactEditSheet`
  functions: `row`, `subtitle`, `save`
- **ExportAllMinutesView.swift** (219 lines) · types: `ExportAllFormat`, `ExportAllMinutesView`, `ExportShareItem`
  functions: `countTitle`, `buttonTitle`, `rangeLine`, `startExport`, `build`, `write`
- **LetterheadAndLogoView.swift** (198 lines) · types: `LetterheadAndLogoView`
  functions: `logoThumbnail`, `refreshPreview`, `importPhoto`, `importFile`
- **LocalRecordingsView.swift** (166 lines) · types: `LocalRecordingsView`
  functions: `storageCard`, `dateTile`, `deviceCapacityBytes`, `subtitle`, `deleteAudio`
- **MinutesLanguageView.swift** (55 lines) · types: `MinutesLanguageView`
- **MinutesStudioSettingsView.swift** (119 lines) · types: `MinutesStudioSettingsView`
  functions: `templateCard`
- **NameAndTitleView.swift** (213 lines) · types: `NameAndTitleView`, `Field`
  functions: `loadIfNeeded`, `loadPhoto`, `save`
- **NotificationsInboxView.swift** (112 lines) · types: `NotificationsInboxView`
  functions: `open`, `dateText`
- **OfflineAnalysisModelsView.swift** (255 lines) · types: `OfflineAnalysisModelsView`
  functions: `modelTitle`, `modelPurpose`, `formattedBytes`, `statusText`, `statusColor`, `primaryActionTitle`, `canDelete`, `refresh`, `requestDownload`, `performVerification`, `performDownload`, `delete`
- **OrganizationDetailsView.swift** (36 lines) · types: `OrganizationDetailsView`
- **ProfileEditorView.swift** (15 lines) · types: `ProfileEditorView`
- **RecordingPlayerView.swift** (228 lines) · types: `RecordingPlayerModel`, `RecordingPlayerView`, `ProgressBars`
  functions: `load`, `togglePlayback`, `skip`, `seek`, `sync`, `stop`, `rateTitle`
- **SettingsComponents.swift** (366 lines) · types: `ProfilePalette`, `ProfileFormatting`, `ProfileStatistics`, `SettingsIconTile`, `SettingsRowLabel`, `SettingsMenuRow`, `ProfileSectionHeader`, `SettingsBanner`, `SettingsStatTile`, `SettingsProfileAvatar`
  functions: `profileSectionRows`, `cleaned`, `isValidName`, `shownOnMinutes`, `recordedDurationText`
- **SettingsView.swift** (479 lines) · types: `SettingsView`
  functions: `verticalProfileMetadata`, `refreshNotificationStatus`, `eraseEverything`
- **SignatureSettingsView.swift** (123 lines) · types: `SignatureSettingsView`
  functions: `loadSaved`, `saveSignature`, `removeSignature`
- **TestMicrophoneView.swift** (253 lines) · types: `MicrophoneTestModel`, `Phase`, `TestMicrophoneView`
  functions: `start`, `beginRecording`, `startMetering`, `stopRecording`, `play`, `stopPlayback`, `audioPlayerDidFinishPlaying`, `finish`, `cleanUpFile`
- **VidurSettingsView.swift** (94 lines) · types: `VidurSettingsView`
- **VoicesSettingsView.swift** (150 lines) · types: `RememberVoicesSheet`, `VoicesSettingsView`
  functions: `point`, `forget`, `forgetAll`

### `Manent/Views/Settings/Components/` — 4 files, 0 functions

- **SettingsAboutAndDiagnosticsSection.swift** (49 lines) · types: `SettingsAboutAndDiagnosticsSection`
- **SettingsSpeechAndAISection.swift** (49 lines) · types: `SettingsSpeechAndAISection`
- **SettingsStorageAndCacheSection.swift** (39 lines) · types: `SettingsStorageAndCacheSection`
- **SettingsThemeAndAppearanceSection.swift** (39 lines) · types: `SettingsThemeAndAppearanceSection`

### `Manent/Views/Setup/` — 9 files, 43 functions

- **AddPeopleSheet.swift** (223 lines) · types: `AddPeopleSheet`, `NewPersonSheet`
  functions: `contactRow`, `selectedParticipant`, `isSelected`, `toggle`, `field`, `create`
- **AppleCalendarAccessView.swift** (97 lines) · types: `AppleCalendarAccessView`
  functions: `tapAccess`
- **AudioImportView.swift** (246 lines) · types: `AudioImportView`
  functions: `loadFileDetails`, `startImport`
- **MeetingTemplatePicker.swift** (53 lines) · types: `MeetingTemplatePicker`
- **PrepAgendaEditor.swift** (418 lines) · types: `AgendaPoints`, `AgendaPointItem`, `AgendaRowHeightKey`, `PrepAgendaEditor`, `AgendaPointRow`
  functions: `cleaned`, `parse`, `join`, `splitSentences`, `splitEdit`, `reduce`, `loadIfNeeded`, `commit`, `reloadIfChangedElsewhere`, `binding`, `handleEdit`, `submit`, `addPoint`, `remove`, `move`, `pruneBlankPoints`, `isBlank`, `focus`, `dragChanged`, `dragEnded`
- **PrepComponents.swift** (128 lines) · types: `PrepStyle`, `PrepCard`, `PrepSectionLabel`, `PrepConfirmButton`, `PrepCloseButton`, `PrepAvatar`, `PrepPersonRow`
  functions: `styled`
- **PrepSchedulingComponents.swift** (251 lines) · types: `PrepKeyboard`, `PrepPill`, `PrepDateTimeValue`, `MeetingDateTimeEditor`, `MeetingDateTimeSheet`, `FollowUpPickerSheet`
  functions: `dismiss`, `timeRow`, `lengthText`, `optionRow`
- **RepeatPickerSheets.swift** (107 lines) · types: `CustomRepeatSheet`, `RepeatPickerSheet`
  functions: `optionRow`
- **ScheduleMeetingView.swift** (435 lines) · types: `ScheduleMeetingView`
  functions: `openActionRow`, `rowLabel`, `dismissKeyboard`, `prepare`, `requestClose`, `save`, `finishAfterSave`

### `Manent/Views/Vidur/` — 10 files, 50 functions

- **AskAIAssistantSheet+Asking.swift** (288 lines)
  functions: `submit`, `appendNote`, `run`, `pendingBinding`, `confirmPending`, `cancelPending`, `openRecorder`, `open`, `send`, `apply`, `settlePendingItems`, `conversationHistory`, `widerScopes`, `otherMeetingFacts`, `sourceMeetings`
- **AskAIAssistantSheet+Conversation.swift** (256 lines)
  functions: `activateConversation`, `persistConversation`, `newChat`, `startPrewarm`, `loadPersistedHistory`, `refreshAssistant`, `conversationRow`, `answerRow`, `openSearch`, `isCurrentMeeting`, `canPlay`, `openSource`, `openTask`, `meetingExists`, `requestCompletion`, `confirmCompletion`, `sendTyped`
- **AskAIAssistantSheet.swift** (252 lines) · types: `VidurTaskCompletion`, `AskAIAssistantSheet`
  functions: `closeSheet`
- **VidurActionViews.swift** (268 lines) · types: `VidurPromptBubble`, `VidurActionCard`
  functions: `row`, `scheduleEditor`, `peopleBinding`
- **VidurAnswerViews.swift** (338 lines) · types: `VidurAnswerCardModel`, `VidurTryInstead`, `Action`, `VidurAssistantMessage`
  functions: `make`, `keyTerm`, `chipTitle`, `resultRows`, `detail`, `taskRows`
- **VidurChatComponents.swift** (93 lines) · types: `VidurSectionLabel`, `VidurAvatar`, `VidurFlowLayout`, `VidurTypingIndicator`
  functions: `sizeThatFits`, `placeSubviews`
- **VidurChatModels.swift** (78 lines) · types: `VidurConversationItem`, `Phase`, `VidurTaskKey`, `VidurSessionStore`
  functions: `key`, `items`, `save`, `clear`
- **VidurComposer.swift** (61 lines) · types: `VidurComposer`
- **VidurConversationViews.swift** (153 lines) · types: `VidurFollowUpChips`, `VidurConversationRow`, `VidurEmptyState`, `Recent`
  functions: `row`
- **VidurStyle.swift** (34 lines) · types: `VidurStyle`

### `OfflineEngineKit/` — 2 files, 5 functions

- **AnalysisTypes.swift** (189 lines) · types: `OfflineAnalysisContract`, `AnalysisTurn`, `SourceEvidence`, `SuggestedTask`, `SupportedPoint`, `LocalAnalysisResult`, `CodingKeys`, `AnalysisStageTimings`
  functions: `sanitized`, `grounded`, `keep`, `copiesPromptExample`, `validate`
- **EngineLog.swift** (7 lines) · types: `EngineLog`

### `OfflineEngineKit/Evaluation/` — 3 files, 20 functions

- **BenchmarkRunner.swift** (110 lines) · types: `BenchmarkResult`, `OfflineBenchmarkRunner`
  functions: `currentFootprintBytes`, `run`, `save`
- **MeetingEvaluation.swift** (273 lines) · types: `EvaluationMemory`, `EvaluationPeakSampler`, `EvaluationStageLog`, `EvaluationResult`, `Turn`, `Action`, `Timings`, `TranslatedTurn`, `Speech`, `StageMark`, `MeetingEvaluation`
  functions: `footprintBytes`, `start`, `record`, `stop`, `mark`, `snapshot`, `makeEvaluationPipeline`, `run`
- **SpeechDiagnostics.swift** (89 lines) · types: `SpeechDecodeStats`, `SpeechDiagnostics`, `Store`
  functions: `add`, `rounded`, `record`, `read`, `clear`, `totals`, `lastRun`, `reset`

### `OfflineEngineKit/Extraction/` — 11 files, 101 functions

- **ActionExtraction+Deadlines.swift** (46 lines)
  functions: `splitDeadline`
- **ActionExtraction+EnglishRequests.swift** (189 lines) · types: `RuleKind`, `Rule`
  functions: `englishRuleSpecs`, `add`, `englishRules`, `captures`, `activeFromProgressive`, `capitalizingAttendees`, `extract`, `makeTask`
- **ActionExtraction+HindiRequests.swift** (154 lines) · types: `Light`, `Person`, `Tail`
  functions: `add`, `hinglishTask`
- **ActionExtraction.swift** (339 lines) · types: `ExtractionContext`, `ActionExtractor`, `Reply`
  functions: `tasks`, `isRefusedRequest`, `sentencePieces`, `splitRunOn`, `replies`, `replyWindow`, `wordCount`, `isCancellation`, `isCancelled`, `isRefusal`, `isAcceptance`, `replace`, `core`, `isDevanagari`, `isGenericSpeakerLabel`, `resolveOwner`, `startsWithVerb`, `baseFormFirstVerb`, `isVerbWord`
- **DecisionExtractor.swift** (83 lines) · types: `DecisionExtractor`
  functions: `isDecision`, `has`, `minuteText`
- **HindiMeetingExtractor+Runner.swift** (332 lines) · types: `LeadScan`, `Proposal`, `Draft`, `Runner`
  functions: `run`, `prescan`, `isNameCandidate`, `isKnownPerson`, `ownerName`, `scanLead`, `processClause`, `addTopic`, `topicTitle`, `splitTopics`, `handleAgenda`, `addEnglishTopics`, `subjectTitle`, `qualifier`, `handleOpen`
- **HindiMeetingExtractor+RunnerDecisions.swift** (210 lines)
  functions: `isDayNumber`, `article`, `phrase`, `addDecision`, `recentProposal`, `handleDecision`, `applyDecision`, `handleProposal`, `handleOpinion`
- **HindiMeetingExtractor+RunnerTasks.swift** (221 lines)
  functions: `resolvedSpeaker`, `handleTask`, `mergePromise`, `findDeadline`, `finishTasks`
- **HindiMeetingExtractor.swift** (221 lines) · types: `HindiKeyedTask`, `HindiDecision`, `HindiOpenIssue`, `HindiTopic`, `HindiOpinion`, `HindiAnalysis`, `HindiMeetingExtractor`, `Person`, `Inflection`
  functions: `isClaimed`, `analyze`, `settlesChoice`, `futureRequestLemma`, `add`
- **TaskFinding.swift** (295 lines) · types: `TaskFinding`, `TaskLineKind`, `TaskLineReview`, `TaskStepCounts`, `TaskStepCooling`, `TaskStepDiagnostics`, `Store`, `TaskFindingPlanner`, `Line`
  functions: `waitUntilCool`, `lastRun`, `reset`, `record`, `lines`, `windows`, `promptText`, `speakerTag`, `candidateNames`, `add`, `spokenPeople`, `isGrammarSafe`, `lineVerdictGrammar`, `lineVerdictTokens`, `reviewGrammar`, `verifiedOwner`, `ownerContext`, `markedIndices`
- **TaskGrounding.swift** (189 lines) · types: `TaskGrounding`, `Source`
  functions: `source`, `citedText`, `nameWords`, `isName`, `mentions`, `mentionedPersons`, `samePerson`, `groundedOwner`, `hindiWeekday`, `dayNumber`, `timeIdentity`, `claimDetailsMatch`, `verifiedDeadline`, `groundedDeadline`, `anchored`

### `OfflineEngineKit/Minutes/` — 7 files, 96 functions

- **MinutesBuilder.swift** (737 lines) · types: `MinutesBuilder`, `Input`, `OverviewNames`, `TopicDraft`, `Assembler`
  functions: `build`, `nameParts`, `overviewNames`, `isUsableOverviewSentence`, `isSpokenFragment`, `words`, `shortPhrase`, `splitReason`, `firstDate`, `hasDeterminer`, `isVendorLike`, `topicTitle`, `formalResolution`, `rationaleSuffix`, `resolvedClause`, `englishSubject`, `openIssueText`, `priceReason`, `becauseReason`, `findRationale`, `wordsForRationale`, `firstTurn`, `speakerName`, `turnIndices`, `topicIndex`, `ensureTopic`, `hasDeferral`, `normalizedKey`, `run`, `buildResolutions`, `addDecisionBullets`, `hasDeterminerPublic`, `buildOpenIssues`, `addOpinionBullets`, `canonicalOwner`, `buildAction`, `finalizeTopics`, `summaryNames`, `buildSummary`, `hasTranscriptEvidence`, `append`
- **MinutesComposer.swift** (265 lines) · types: `MinutesComposer`
  functions: `list`, `englishDeadline`, `words`, `related`, `unique`, `stripPeriod`, `summaryDeadline`, `actionTitle`, `followUpSentence`, `taskLine`, `withArticle`, `workTopics`, `executiveSummary`, `discussion`
- **MinutesContent.swift** (185 lines) · types: `MinutesOutcome`, `Kind`, `MinutesTopic`, `MinutesResolution`, `MinutesAction`, `MinutesOpenIssue`, `SuggestedAttendee`, `MinutesNextMeeting`, `MinutesSummaryStatement`, `MinutesContent`, `CodingKeys`
  functions: `resolved`, `deferred`, `open`, `replacingSummary`
- **MinutesDates.swift** (172 lines) · types: `DueDateResolver`, `NextMeetingFinder`
  functions: `resolve`, `shifted`, `dayNumber`, `monthNumber`, `explicitDate`, `pad`, `format`, `isNextMeetingReference`, `find`
- **MinutesDiscussionWriter.swift** (191 lines) · types: `MinutesDiscussionWriter`, `Line`
  functions: `windows`, `size`, `promptLines`, `points`, `stem`, `words`, `isSupported`, `verified`
- **MinutesNames.swift** (285 lines) · types: `MinutesRegex`, `NameMention`, `Kind`, `NameMentions`, `SpeakerNameInference`, `AttendeeSuggester`, `Entry`
  functions: `replace`, `firstMatch`, `matches`, `isNameToken`, `displayName`, `scan`, `isGenericLabel`, `infer`, `rank`, `suggest`, `record`
- **MinutesSummaryWriter.swift** (204 lines) · types: `SummaryFacts`, `MinutesSummaryWriter`
  functions: `json`, `make`, `addPerson`, `verify`, `split`, `repeats`, `stem`, `words`, `isSupported`

### `OfflineEngineKit/Model/` — 8 files, 85 functions

- **ComputeEnvironment.swift** (51 lines) · types: `ComputePlacement`, `ComputeEnvironment`, `Flag`
  functions: `get`, `set`, `setGPUAvailable`, `needsReload`
- **LocalLanguageModel.swift** (849 lines) · types: `LocalLanguageModel`, `OverviewInput`, `DiscussionAnswer`, `Point`, `SummaryAnswer`, `ReviewAnswer`, `EvidenceSelection`, `GrammarCache`, `TranslationInputLine`, `TranslationReply`, `Line`
  functions: `promptContext`, `makePrompt`, `encoded`, `cacheKey`, `remember`, `commonPrefixLength`, `reusablePrefixLength`, `keepSharedPrefix`, `outputBudget`, `inputTokenCount`, `analyze`, `logRun`, `groundedTokenCount`, `answer`, `draftOverviewContext`, `reviewCaptionContext`, `writeDiscussion`, `writeSummary`, `dataLiteral`, `markTaskLines`, `reviewTaskLine`, `block`, `selectEvidence`, `evidenceResponse`, `runConstrained`, `withPrefilledPrompt`, `decode`, `fittingTokens`, `requiredTokenCount`, `text`, `sampleConstrained`, `promptTokenCount`, `generateRag`, `makeTranslationPrompt`, `translationPlan`, `translateToEnglish`
- **ModelCallLedger.swift** (50 lines) · types: `ModelCallLedger`, `Totals`
  functions: `reset`, `record`, `addModelCalls`
- **ModelMemoryAdmission.swift** (67 lines) · types: `LocalModelConfiguration`, `ModelMemoryAdmission`, `DeviceConditions`
  functions: `check`, `footprint`, `checkCurrentFootprint`
- **ModelStore.swift** (450 lines) · types: `ModelAsset`, `ModelProfile`, `ModelReadiness`, `ModelStorageCapacity`, `OfflineError`, `OfflineModelStore`, `AssetMetadata`
  functions: `shortage`, `profiles`, `privateDirectory`, `modelsRoot`, `profileDigest`, `directory`, `directoryURL`, `validateAsset`, `metadata`, `readiness`, `isInstalled`, `removeRetiredModels`, `removeRetiredModelsOnce`, `remove`, `hash`, `verifiedFolder`, `availableCapacity`, `remainingDownloadBytes`, `storageCapacity`, `install`, `repair`, `finishInstallation`
- **PartialAnalysisSalvage.swift** (55 lines) · types: `PartialAnalysisSalvage`
  functions: `salvage`
- **PromptNormalizer.swift** (143 lines) · types: `PromptNormalizer`, `Entry`, `ChunkCueDetector`
  functions: `pieces`, `romanText`, `romanized`, `restoringQuotes`, `restore`, `points`, `needsModel`
- **ResumableModelDownloader.swift** (114 lines) · types: `ModelDownloadTransport`, `SessionModelTransport`, `ResumableModelDownloader`, `NonRetryable`
  functions: `fetch`, `isPermanentFailure`, `download`

### `OfflineEngineKit/Pipeline/` — 9 files, 113 functions

- **MeetingAnalysisBackend.swift** (131 lines) · types: `MeetingAnalysisSession`, `MeetingAnalysisBackend`, `LocalMeetingAnalysisBackend`
  functions: `draftOverviewContext`, `reviewCaptionContext`, `writeSummary`, `writeDiscussion`, `translateToEnglish`, `inputTokenCount`, `analyze`, `markTaskLines`, `reviewTaskLine`, `verifiedFolder`, `transcribe`, `diarize`, `diarizeWithEmbeddings`, `embedVoiceSample`, `makeSession`, `isInstalled`, `releaseSpeechEngine`
- **MeetingAnalysisCheckpoint.swift** (136 lines) · types: `VidurModel`, `MeetingAnalysisStage`, `MinutesDraftStep`, `TranscriptCorrection`, `MeetingAnalysisCheckpoint`, `PreparedRecordingChunk`
  functions: `migrateSavedSelection`, `excludingUnresolvedCaptions`
- **MeetingAnalysisPipeline+CaptionRetry.swift** (92 lines)
  functions: `isCaptionDisagreement`, `isUncoveredCaption`, `retryCaptionDisagreements`, `words`, `confirm`
- **MeetingAnalysisPipeline+Checkpoints.swift** (116 lines)
  functions: `checkpointURL`, `preparationDirectory`, `preAnalysisURL`, `loadPreAnalysis`, `savePreAnalysis`, `removePreAnalysis`, `preparationURL`, `preparedWindows`, `savedCheckpoint`, `discardCheckpoint`, `discardCheckpointAndWait`, `removeCheckpoint`, `removeSavedWork`
- **MeetingAnalysisPipeline+Chunking.swift** (188 lines)
  functions: `findTasks`, `modelCall`, `mark`, `fittedAnalysisChunks`, `fit`, `assignSpeakers`, `splitTurns`, `analysisChunks`, `inputBytes`
- **MeetingAnalysisPipeline+Questions.swift** (58 lines)
  functions: `answer`, `rankedQuestionChunks`, `score`
- **MeetingAnalysisPipeline+VoiceEnrolment.swift** (29 lines)
  functions: `diarizationModelRevision`, `embedVoiceSample`
- **MeetingAnalysisPipeline.swift** (840 lines) · types: `MeetingAnalysisPipeline`
  functions: `defaultResourceGate`, `prepareRecordingChunk`, `speechRequest`, `transcribeReusingPreparedWindows`, `preAnalyzeRecording`, `waitForRecordingWork`, `modelReadiness`, `missingModels`, `requiredProfiles`, `run`, `save`, `reprocessTranscript`, `analyzeTranscript`, `currentSession`, `analyzeOnce`, `analyzeChunk`, `writeDiscussion`, `translate`, `translateOnce`, `checkConditions`, `elapsedMs`
- **RecordingReuse.swift** (243 lines) · types: `TranscriptReuseSummary`, `TranscriptReuseRegistry`, `TimeGap`, `PreparedTranscriptPlan`, `PreAnalysisEntry`, `PreAnalysisStore`, `RecordingReuse`
  functions: `summary`, `record`, `clear`, `plan`, `contiguousPrefixTurns`, `offsetGapTurns`, `extractAudio`, `removeClip`, `chunkKey`, `contextKey`

### `OfflineEngineKit/Reducer/` — 6 files, 103 functions

- **MeetingAnalysisReducer+Certainty.swift** (83 lines)
  functions: `clauseKey`, `isUndecidedSentence`, `isWorkRequest`, `isNonCommittalSentence`
- **MeetingAnalysisReducer+Discussion.swift** (110 lines)
  functions: `strippedSpeakerPrefix`, `isDiscussionNoise`, `openQuestionText`, `teamVoice`, `isInstructionOrFragment`, `isClippedTaskTitle`
- **MeetingAnalysisReducer+Grounding.swift** (156 lines) · types: `Grounding`, `Focus`
  functions: `glossSentences`, `gloss`, `sentences`, `focus`, `hasRelevantEvidence`, `isUndecidedPoint`, `isRequestOnly`, `focusKeys`, `sharesFocus`, `deduplicateOpenIssues`, `isGroundedCommitment`
- **MeetingAnalysisReducer+OpenMatters.swift** (167 lines)
  functions: `subjectStems`, `openSubjectSets`, `sameMatter`, `assertsOutcome`, `claimsOpenMatterSettled`, `titleWords`, `isDiscussionTitle`, `hasExplicitRequest`, `isNonActionTask`, `hasHindiRequestOrPromise`, `stems`, `stem`, `category`
- **MeetingAnalysisReducer+Tasks.swift** (599 lines)
  functions: `tasksFromFindings`, `sameOwner`, `isContinuation`, `groundedTitle`, `cleanFindingTitle`, `baseVerb`, `isShortAcknowledgement`, `isNonRequestQuestion`, `openingName`, `soleNamedPerson`, `isFirstPersonLine`, `namedIn`, `tidyTaskTitle`, `supersedeReassignedTasks`, `position`, `overlaps`, `workTopic`, `isHindiGrounded`, `mergeTasks`, `removeRescindedDecisions`, `explicitDecisions`, `unresolvedOutcomes`, `groundedSentences`, `sentences`, `polished`, `polishedTask`, `cleanedOptional`, `uniqueEvidence`, `nearDuplicate`, `sameTask`, `verbAndObject`, `deadlineKey`, `turnsNearby`, `sameObjectNearby`, `decisionTokens`, `sameDecisionSubject`, `mergeBySubject`, `same`, `completeness`, `actionTokens`, `sharedEvidence`, `meaningfulTokens`, `normalize`, `isSubstantive`
- **MeetingAnalysisReducer.swift** (632 lines) · types: `ReducedMeetingAnalysis`, `MeetingAnalysisReducer`
  functions: `reduce`, `composeMinutes`, `isTranscriptCopy`, `isContentlessDecision`, `hindiDecisionPoints`, `hindiOpenPoints`, `cleanedPoint`, `isSpeakerLabel`, `cleanedTask`, `englishTask`, `englishPoint`, `plausibleDeadline`, `sentenceKeys`, `overlapsSettled`, `composeExecutiveSummary`, `verifiedOverviewContext`, `words`, `isSummaryContext`, `deduplicatePoints`, `mergePoints`, `deduplicateTasks`, `reconcileExplicitTransfers`, `position`, `applyLaterTaskUpdates`

### `OfflineEngineKit/Speakers/` — 4 files, 10 functions

- **SpeakerDiarizationOutput.swift** (14 lines) · types: `SpeakerDiarizationOutput`
- **SpeakerLabel.swift** (22 lines) · types: `SpeakerLabel`
  functions: `isVoiceLabel`, `isGeneric`
- **VoiceMatcher.swift** (197 lines) · types: `VoiceMatchConfig`, `VoiceCluster`, `VoiceMatchStatus`, `VoiceMatch`, `VoiceMatcher`
  functions: `clusters`, `match`, `assign`, `optimalAssignment`
- **VoiceProfile.swift** (110 lines) · types: `SpeakerEmbeddingMath`, `VoiceProfile`, `LearnResult`
  functions: `normalized`, `cosine`, `learn`, `similarity`

### `OfflineEngineKit/Speech/` — 4 files, 65 functions

- **LocalSpeech.swift** (745 lines) · types: `LocalOnlyWhisper`, `LocalWhisperTokenizer`, `SpeakerSpan`, `SpeechEngineCache`, `LocalSpeech`, `RegionPass`, `RegionDecode`, `PhraseTally`, `NemotronCaptionReplay`, `LiveModel`
  functions: `loadTokenizerIfNeeded`, `token`, `encode`, `decode`, `convertTokenToId`, `convertIdToToken`, `splitToWordTokens`, `take`, `put`, `evict`, `claimPrewarm`, `transcribe`, `transcribeWholeFile`, `transcribeRegions`, `planRegions`, `decodeRegion`, `keep`, `releaseCachedEngine`, `promptTokens`, `count`, `phraseTurns`, `turn`, `flush`, `diarize`, `diarizeWithEmbeddings`, `loadDiarizerModels`, `load`, `diarizeOnce`, `run`, `embedVoiceSample`, `download`, `openLiveModel`, `process`, `finish`, `words`
- **SpeechLanguageResolver.swift** (131 lines) · types: `RegionLanguageEvidence`, `SpeechLanguageResolver`
  functions: `canonical`, `isConfident`, `resolve`, `needsRedecode`, `confidence`, `scriptCounts`, `scriptContradicts`, `alternate`
- **SpeechRegionPlanner.swift** (245 lines) · types: `SpeechRegion`, `SpeechRegionPlanner`, `Parameters`
  functions: `frameEnergies`, `speechMask`, `percentile`, `spans`, `merge`, `mergeShort`, `fits`, `quietestTime`, `split`, `pad`, `plan`, `missingIntervals`, `shifted`
- **SpeechVocabulary.swift** (156 lines) · types: `SpeechVocabulary`, `Style`, `SpeechLanguageMemory`, `SpeechPromptMode`, `SpeechPromptSettings`, `SpeechRequest`, `SpeakerClusterMerge`
  functions: `make`, `promptText`, `remember`, `apply`, `mergeExcess`

### `OfflineEngineKit/Text/` — 9 files, 72 functions

- **HindiRomanizer.swift** (270 lines) · types: `HindiRomanizer`, `Vowel`, `Syllable`
  functions: `romanize`, `flush`, `isWordScalar`, `romanizeWord`, `code`, `droppable`, `markNasal`, `consonant`, `nuktaConsonant`, `vowelSign`, `independentVowel`
- **HindiText+Loanwords.swift** (224 lines) · types: `LoanSignature`, `LoanEntry`, `LoanCache`
  functions: `get`, `set`, `consonantClass`, `matraClass`, `standaloneVowelClass`, `loanSignature`, `fuzzyLoanword`, `lookup`, `fusedSplit`, `englishPhrase`
- **HindiText+Tokenizing.swift** (205 lines)
  functions: `isTrimmable`, `tokenize`, `mergeLets`, `text`, `clauses`, `isRomanHindiWord`, `looksRomanizedHindi`, `looksHindi`, `claimKey`, `capitalizeFirst`, `lowercaseFirst`
- **HindiText+Transliteration.swift** (213 lines)
  functions: `consonant`, `vowelSign`, `independentVowel`, `transliterate`, `skeleton`, `editDistance`, `namesMatch`, `matchParticipant`, `isClipped`, `displayName`
- **HindiText.swift** (96 lines) · types: `HindiToken`, `HindiText`
  functions: `isDevanagari`, `containsDevanagari`, `normalized`, `isKnownWord`, `isRefusal`, `hasAcceptanceCue`
- **RegexCache.swift** (47 lines) · types: `RegexCache`, `Key`, `Storage`
  functions: `regex`
- **TranscriptNumbers.swift** (223 lines) · types: `TranscriptNumbers`, `SourceNumbers`, `Piece`
  functions: `accepts`, `sourceNumbers`, `endRun`, `englishValues`, `tokenize`, `normalized`, `lexicon`
- **TranscriptTranslation.swift** (293 lines) · types: `TurnTranslation`, `TranscriptTranslation`, `EvidenceMapper`, `Entry`
  functions: `needsTranslation`, `processingTurns`, `originalEvidence`, `processingEvidence`, `words`, `wordTokens`, `validated`, `reconcile`, `base`, `cutPoints`, `languageNote`, `remap`, `original`, `processing`, `points`
- **WordLists.swift** (54 lines) · types: `WordLists`

### `OfflineEngineKit/Vidur/` — 26 files, 218 functions

- **OfflineProcessingGate.swift** (37 lines) · types: `OfflineProcessingGate`, `State`
  functions: `enter`, `leave`, `begin`, `end`, `run`
- **VidurAddressPrefix.swift** (9 lines) · types: `VidurAddressPrefix`
  functions: `stripLeading`
- **VidurAnswerEngine.swift** (312 lines) · types: `VidurEngineResult`, `VidurAnswerEngine`
  functions: `answer`, `answerGrounded`, `answerRag`, `prewarm`, `evict`, `evictIfIdle`, `ensureNotProcessing`, `loadedSession`, `scheduleIdleEviction`, `startObservingIfNeeded`, `acquire`, `release`
- **VidurAnswerHygiene.swift** (336 lines) · types: `VidurNaturalDates`, `VidurSpokenDates`, `VidurDecisionText`, `VidurLeakFilter`, `VidurContradictionFix`, `VidurContradictionGuard`
  functions: `rewrite`, `group`, `zone`, `describe`, `minutesTexts`, `prefer`, `clean`, `isSubstantial`, `hasBlockTerms`, `scrub`, `sentences`, `isBlockTalk`, `dropBlockTalk`, `clauses`, `subjectWords`, `conflictingSubject`, `fix`
- **VidurBM25.swift** (42 lines) · types: `VidurRankedHit`, `VidurBM25`
  functions: `rank`
- **VidurCommand.swift** (94 lines) · types: `VidurRepeat`, `VidurScheduleDraft`, `VidurActionDraft`, `VidurScreen`, `VidurCommand`, `VidurCommandOutcome`, `VidurCapabilities`
  functions: `cannot`
- **VidurCommandParser.swift** (292 lines) · types: `VidurCommandParser`
  functions: `parse`, `stripFiller`, `isStartRecording`, `completeQuery`, `importantRequest`, `meetingQuery`, `openRequest`, `isSchedule`, `scheduleDraft`, `takePeople`, `splitNames`, `cleanTitle`, `actionRequest`, `stripTrailingConnector`
- **VidurConversation.swift** (213 lines) · types: `VidurMeetingBrief`, `VidurAssistantContext`, `VidurProactive`, `VidurConversationRoute`, `VidurConversationRouter`, `VidurConfirmation`
  functions: `clock`, `dayName`, `suggestions`, `followUps`, `route`, `answer`
- **VidurExperience.swift** (222 lines) · types: `VidurDayPart`, `VidurGreeting`, `VidurInsight`, `VidurSmartSuggestion`, `VidurAnswerShape`, `VidurFallback`, `VidurAnswerLayout`, `VidurLatency`
  functions: `dayPart`, `title`, `line`, `actions`, `smartSuggestions`, `add`, `of`, `isSearchMiss`, `notFound`, `parse`
- **VidurGist.swift** (268 lines) · types: `VidurGist`, `VidurAnswerPolish`
  functions: `isPunctuation`, `bare`, `cleanWords`, `firstHit`, `capitalized`, `clause`, `replaceCore`, `topicHits`, `request`, `polish`, `chipSpeaker`
- **VidurGroundedAnswer.swift** (295 lines) · types: `VidurAnswerLanguage`, `VidurChatTurn`, `VidurSnippet`, `VidurGroundedRequest`, `VidurGroundedResult`, `VidurModelAnswer`, `VidurGroundedSession`, `VidurGroundedPrompt`, `VidurGroundedParser`, `Wire`, `VidurGroundedFitter`
  functions: `detect`, `groundedTokenCount`, `answer`, `notDiscussed`, `scrub`, `systemPrompt`, `make`, `parse`, `salvage`, `citedIndices`, `isNotDiscussed`, `fit`, `texts`, `clip`
- **VidurKnowledge.swift** (178 lines) · types: `VidurMeetingTurn`, `VidurMeetingLine`, `VidurMeetingTask`, `VidurMeetingRecord`, `VidurQuickIntent`, `VidurQuickConfidence`, `VidurQuickSource`, `VidurQuickTask`, `VidurQuickAnswer`
- **VidurQuestionNormalizer.swift** (207 lines) · types: `VidurQuestionNormalizer`, `Lexicon`
  functions: `isKnown`, `lexicon`, `add`, `addName`, `isPlainLatin`, `normalize`, `fix`, `isWordScalar`, `repair`, `isStandalone`, `split`, `closest`, `consider`, `withinOneEdit`
- **VidurQuestionParser.swift** (344 lines) · types: `VidurQuickTaskFilter`, `VidurParsedQuestion`, `VidurQuestionParser`, `TimeScope`
  functions: `parse`, `has`, `phrase`, `timeScope`, `interval`, `week`, `month`
- **VidurQuickAnswerer.swift** (234 lines) · types: `VidurQuickAnswerer`
  functions: `answer`, `naturalized`, `natural`, `resolve`, `strength`, `answerOnce`, `add`, `isFollowUp`, `merge`, `suggestions`, `finish`
- **VidurQuickContext.swift** (161 lines) · types: `VidurSection`, `VidurQuickContext`
  functions: `make`, `day`, `longDate`, `dueDay`, `title`, `label`, `source`, `displayName`, `speakerWord`, `timecode`, `plural`, `matchesTopic`, `excerpt`
- **VidurQuickSections.swift** (444 lines) · types: `VidurQuickSections`
  functions: `render`, `empty`, `tasks`, `ownerAnswer`, `lines`, `attendance`, `agenda`, `summary`, `duration`, `durationText`, `date`, `meetingList`, `nextMeeting`, `hasDate`
- **VidurRetriever.swift** (62 lines) · types: `VidurRetriever`
  functions: `rankTurns`, `meetingKey`, `window`, `clipped`
- **VidurRx.swift** (53 lines) · types: `VidurRx`
  functions: `regex`, `captures`, `matches`, `take`, `replacing`, `tidy`
- **VidurScopeWidening.swift** (33 lines) · types: `VidurScopeNote`
  functions: `isUnrecorded`, `note`, `prefixed`, `strip`
- **VidurScript.swift** (233 lines) · types: `VidurScript`, `VidurPerson`, `VidurPersonIndex`
  functions: `isDevanagari`, `skeleton`, `push`, `words`, `keys`, `isGenericLabel`, `firstToken`, `sameName`, `person`, `matches`, `mentions`
- **VidurSmallTalk.swift** (188 lines) · types: `VidurSmallTalkIntent`, `VidurSmallTalkReply`, `VidurSmallTalk`
  functions: `normalize`, `intent`, `reply`, `pick`, `statusLine`, `capabilityChips`
- **VidurTitleMatcher.swift** (55 lines) · types: `VidurNamedItem`, `VidurTitleMatcher`
  functions: `words`, `wordsMatch`, `best`
- **VidurTokenizer.swift** (64 lines) · types: `VidurTokenizer`
  functions: `tokens`, `normalize`
- **VidurTopicSearch.swift** (285 lines) · types: `VidurTopicSearch`, `Doc`, `Hit`
  functions: `docs`, `speakerMatches`, `mentionsPerson`, `search`, `place`, `line`, `spoken`, `lowercasedFirst`, `isSame`, `ownerSentence`, `personDigest`
- **VidurWhenParser.swift** (268 lines) · types: `VidurWhen`, `VidurWhenParser`
  functions: `takeRepeat`, `takeDuration`, `minutes`, `extract`, `day`, `extractTime`, `resolveHour`, `nextWeekday`, `monthDay`, `resolveStart`, `resolveDue`

### `OfflineEngineKit/Vidur/Rag/` — 6 files, 69 functions

- **VidurRagAnswer.swift** (233 lines) · types: `VidurRagRequest`, `VidurRagModelResult`, `VidurRagSource`, `VidurRagSources`, `VidurRagAnswerParser`, `VidurRagCitations`, `VidurRagGuard`
  functions: `partialAnswer`, `trimmed`, `clean`, `citedBlocks`, `sources`, `source`, `unique`, `isFaithful`, `unsupportedTerms`, `isCalendarWord`, `words`
- **VidurRagIndex.swift** (516 lines) · types: `VidurRagKind`, `VidurRagPassage`, `VidurRagChunk`, `VidurRagMeeting`, `VidurRagIndex`, `Builder`, `VidurRagFormat`, `VidurRagHasher`, `VidurRagIndexCache`, `Box`
  functions: `facts`, `build`, `fingerprint`, `remember`, `append`, `add`, `addTranscript`, `make`, `day`, `longDate`, `time`, `nonEmpty`, `title`, `speakerName`, `passageSpeaker`, `timecode`, `line`, `clip`, `withRoman`, `durationText`, `factsText`, `get`, `set`, `index`, `reset`
- **VidurRagPrompt.swift** (340 lines) · types: `VidurRagBlock`, `VidurRagPromptInput`, `VidurRagPrompt`, `VidurRagPromptBuilder`, `Shape`
  functions: `estimateTokens`, `resolveLanguage`, `languageRule`, `systemPrompt`, `header`, `excerpt`, `line`, `makeBlocks`, `shownBody`, `firstSentence`, `historyLines`, `shrink`, `build`, `assemble`
- **VidurRagRetriever.swift** (292 lines) · types: `VidurRagQuery`, `VidurRagFilters`, `VidurRagRetrieval`, `VidurRagRetriever`
  functions: `retrieve`, `bestMeeting`, `asksWhoSaid`, `factsBlocks`, `lexicalQuery`, `kinds`, `taskBonus`, `overlaps`, `keys`
- **VidurRagRouting.swift** (83 lines) · types: `VidurRagRouting`
  functions: `isOpenEnded`, `isOwnerQuestion`, `isOutcomeQuestion`, `asksAcrossMeetings`, `canRephrase`, `keepsFacts`
- **VidurRagSession.swift** (11 lines) · types: `VidurRagSession`
  functions: `promptTokenCount`, `generateRag`
