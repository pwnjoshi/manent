# Manent Figma screen inventory

Source: Figma page **Manent v5 · Full flow** (frame `2615:19104`), the design the app is built from.
Each section lists where it lives in the code, then every frame with its Figma node id, so a frame can be
opened in Figma from its id. Paths are under `Manent/`.

The app follows the frames' layout and type, with these deliberate differences everywhere:

- Tap targets stay at least 44 pt even where a frame draws a smaller control.
- Text uses Dynamic Type styles, so it grows with the person's text size.
- Names in the frames are design samples. Tests and previews use invented names.
- A control is only shown when it does something; frames for features the app does not have yet are named in their section's Code line.

Regenerate the frame lists after the design changes: read the page with the Figma tools, list each section's
top-level frames, and keep the code notes in step.

## 01 · Welcome and sign in

Code: `Views/Onboarding/` (OnboardingContainerView, OnboardingWelcomeView, WelcomeAndSignInView, PermissionsPrimerView, ProfileSetupView)

- O1 · Onboarding · Record (`2479:77309`)
- O2 · Onboarding · Minutes (`2479:77329`)
- O3 · Onboarding · Vidur (`2479:77349`)
- O4 · Welcome (`2479:77377`)
- O5 · Continue with Email (`2479:77464`)
- O6 · Verify email (`2479:77530`)

## 02 · Meetings home

Code: `Views/Home/HomeDashboardView.swift`, `HomeCards.swift`, `Views/Setup/NewMeetingSheet.swift`, `Views/Recording/Processing/MeetingSeriesMenu.swift`, `Views/Settings/NotificationsInboxView.swift`

- A2 · Meetings home (`2479:75862`)
- A3 · Create menu (`2479:75931`)
- A4 · All meetings · Upcoming (`2479:80808`)
- A4a · All meetings · Earlier (`2479:80888`)
- Meetings home · First launch (empty) (`2479:66805`)
- Notifications inbox (`2479:74956`)
- Meeting series (`2479:66597`)
- Series options (`2479:66765`)
- Rename series (`2479:66789`)
- Choose meeting series (`2479:66739`)
- Menu · Series (`2479:69036`)
- New series · Alert (`2479:69020`)

## 03 · Schedule a meeting

Code: `Views/Setup/ScheduleMeetingView.swift`, `PrepComponents.swift`, `PrepSchedulingComponents.swift`, `AddPeopleSheet.swift`, `AppleCalendarAccessView.swift`

- C1 · New meeting (`2479:76420`)
- C2 · Typing title (`2479:76470`)
- C3 · Date and time (`2479:76510`)
- C4 · Add people (`2479:76564`)
- C5 · Ready to schedule (`2479:76631`)
- C6 · Scheduled (`2479:76689`)
- Meeting details (`2479:68330`)
- Meeting date · Calendar popover (`2479:69245`)
- Meeting agenda (`2479:68683`)
- Menu · Repeat (`2479:69047`)
- Repeat menu (`2479:68312`)
- Menu · Coordinator (`2479:69058`)
- Add People · Sheet (`2479:68849`)
- Add People · Searching (`2479:69416`)
- New Person · Sheet (`2479:69268`)
- Connect Apple Calendar (`2479:68914`)
- Calendar permission (`2479:68963`)
- Discard meeting changes (`2479:68988`)
- Meeting save failed (`2479:69006`)

## 04 · Prepare and start

Code: `Views/Detail/Prepare/` (`ScheduledMeetingDetailView.swift`), `Views/Recording/MicrophonePermissionView.swift`, `MicrophoneUnavailableView.swift`, `NotesOnlyView.swift`, `Views/Settings/TestMicrophoneView.swift`

- D1 · Prepare meeting (`2479:76761`)
- D1 · Upcoming meeting menu (`2492:13705`)
- Upcoming Design review · Tasks 1 (`2513:14751`)
- Upcoming Design review · Tasks 2 (`2513:14798`)
- Upcoming Design review · Tasks 3 (`2513:14845`)
- Microphone check (`2479:70026`)
- Microphone permission (system prompt) (`2479:70469`)
- Microphone unavailable (`2479:70377`)
- Notes Only (`2479:70412`)

## 05 · Record

Code: `Views/Recording/LiveRecordingView.swift` and its parts (`LiveTranscriptFeedView`, `LiveNoteComposeBar`, `LiveMediaCaptureSheet`, `RecordingNoticesModifier`); Live Activity / Lock Screen frames L1–L3 are not built

- B2 · Recording (`2479:76006`)
- B3 · Finish recording (`2479:76068`)
- B2 · Recording · Paused (`2501:13735`)
- B2 · Recording · Transcript off (`2501:13795`)
- B2 · Recording · Paused · Transcript off (`2501:13855`)
- B2 · Recording · Bookmarked (`2501:13915`)
- B2 · Recording · Paused · Bookmarked (`2501:13975`)
- B2 · Recording · Transcript off · Bookmarked (`2501:14035`)
- B2 · Recording · Paused · Transcript off · Bookmarked (`2501:14095`)
- Add a Note · Compose bar (`2479:70519`)
- Attach a photo (`2479:70336`)
- Camera · Attach Photo (system camera) (`2479:70494`)
- Attach Photo · Gallery picker (`2510:14272`)
- L1 · Dynamic Island (`2479:80620`)
- L2 · Dynamic Island expanded (`2479:80682`)
- L3 · Lock Screen (`2479:80767`)

## 06 · Import audio

Code: `Views/Setup/AudioImportView.swift`

- E1 · Choose audio file (`2479:76810`)
- E2 · Import audio (`2479:76851`)
- Import picker · Client call.m4a (`2506:14495`)
- Import Audio · Client call.m4a (`2506:14534`)
- Import picker · Board review.mp3 (`2506:14641`)
- Import Audio · Board review.mp3 (`2506:14680`)
- Import picker · Voice memo 14.m4a (`2506:14787`)
- Import Audio · Voice memo 14.m4a (`2506:14826`)
- Menu · Import series (`2479:68267`)
- Import · Recorded date popover (`2479:68276`)

## 07 · Processing and speakers

Code: `Views/Recording/Processing/MeetingProcessingView.swift`, `Views/Recording/NameSpeakersView.swift`

- B4 · Writing minutes (`2479:76132`)
- B5 · Name speakers (`2479:76174`)

## 08 · Meeting record

Code: `Views/Detail/MeetingDetailView.swift`, `Views/Detail/Record/` (header, Minutes, Actions, Decisions), `Views/Detail/Transcript/`

- P1 · Meeting record · Minutes (`2479:80929`)
- P1a · Minutes · evidence tapped (`2479:81224`)
- P2 · Meeting record · Actions (`2479:81047`)
- P3 · Meeting record · Decisions (`2479:81150`)
- P4 · Decision detail (`2479:81781`)
- P5 · More menu (`2479:81350`)
- Edit Decision · Sheet (`2479:72050`)
- Keep minutes private (`2479:71845`)
- B6e · Transcript (`2479:80519`)
- Transcript · Filter menu (`2504:14646`)
- Transcript · Search (`2504:15206`)
- Transcript · a person (`2504:14651`)
- Transcript · a person (`2504:14717`)
- Transcript · a person (`2504:14783`)
- Transcript · a person (`2504:14849`)
- Transcript · a person (`2504:14915`)
- Transcript · Launch date (`2504:14981`)
- Transcript · Q4 budget (`2504:15047`)
- Transcript · Checklist owners (`2504:15113`)
- B6f · Edit minutes (`2479:80583`)
- Edit Minutes · Add discussion point (`2511:14461`)
- Recording · Audio player (`2479:75095`)
- Schedule follow-up · Sheet (`2479:69070`)
- Schedule follow-up · Date popover (`2479:69240`)
- Schedule follow-up · Date popover · Ends (`2479:69485`)
- Follow-up · Time entry · Starts (`2479:69490`)
- Follow-up · Time entry · Ends (`2479:69507`)
- Repeat meeting (`2479:73151`)
- Compare a series (`2479:74255`)
- Changes between meetings (`2479:74295`)
- Vidur · This meeting and series (`2479:74460`)
- Answer · This meeting and series (`2479:74517`)

## 09 · Formal minutes (MoM)

Code: `Views/Detail/MoM/` (`MoMDocumentScreen`, `MoMEditMinutesSheet`, `MoMSignatureSheet`, `MoMPDFPreviewView`)

- B6 · Minutes (`2479:76221`)
- B6a · MoM format menu (`2479:78977`)
- Minutes contents (`2479:73750`)
- B6b · MoM PDF preview (`2479:79185`)
- B6c · MoM signed (`2479:79865`)
- B6d · MoM more menu (`2479:80065`)
- Delete meeting · Alert (`2479:70503`)

## 10 · Approve and share

Code: `Views/Detail/Share/` (`MinutesSendSheet`, `MinutesBeforeShareSheet`, `MinutesCelebrationView`), `Views/Detail/Share/MinutesShareFlow.swift`, `Views/Detail/Share/MinutesApprovalView.swift`

- Submit for approval (`2479:74402`)
- Approval submitted (`2479:74428`)
- Approval requires review (`2479:74446`)
- B7 · Send minutes to (v5.1) (`2479:81489`)
- B8 · Confirm send (v5.1) (`2479:81654`)
- B10 · Minutes sent (settled) (`2479:78717`)
- B11 · Delivery status (`2479:81833`)
- Open shared minutes (`2479:71760`)
- Shared minutes (`2479:71785`)
- Confirm an assignment (`2479:73096`)
- Request task correction (`2479:73114`)
- Response recorded (`2479:73135`)

## 11 · Actions

Code: `Views/ActionItems/` (`ActionItemsConsoleView`, `ActionTaskDetailView`, `NewActionSheet`)

- F1 · Actions (`2479:76889`)
- F1a · Actions filter (`2479:80273`)
- F2 · Action detail (`2479:76933`)
- F3 · New action (`2479:76969`)
- Actions filter · Assigned to Me (`2516:19680`)
- Actions filter · Delegated (`2516:19727`)
- Action detail · Share Q4 budget (`2513:14271`)
- Action detail · Confirm speaker names (`2513:14391`)
- Action detail · Update design tokens (`2513:14511`)
- Action detail · Book October retro (`2513:14631`)
- New Action · Due popover (`2479:73348`)
- Menu · New Action meeting (`2479:73353`)
- Menu · New Action owner (`2479:73360`)
- Mark done for someone else · Alert (`2479:73388`)
- Actions · Completion 1 (`2515:14985`)
- Actions · Completion 2 (`2515:15027`)
- Actions · Completion 3 (`2515:15069`)
- Actions · Completion 4 (`2515:15111`)
- Actions · Completion 5 (`2515:15153`)
- Actions · Completion 6 (`2515:15195`)
- Actions · Completion 7 (`2515:15237`)
- Actions · Completion 8 (`2515:15279`)
- Actions · Completion 9 (`2515:15321`)
- Actions · Completion 10 (`2515:15363`)
- Actions · Completion 11 (`2515:15405`)
- Actions · Completion 12 (`2515:15447`)
- Actions · Completion 13 (`2515:15489`)
- Actions · Completion 14 (`2515:15531`)
- Actions · Completion 15 (`2515:15573`)
- Actions · Completion 16 (`2515:15615`)
- Actions · Completion 17 (`2515:15657`)
- Actions · Completion 18 (`2515:15699`)
- Actions · Completion 19 (`2515:15741`)
- Actions · Completion 20 (`2515:15783`)
- Actions · Completion 21 (`2515:15825`)
- Actions · Completion 22 (`2515:15867`)
- Actions · Completion 23 (`2515:15909`)
- Actions · Completion 24 (`2515:15951`)
- Actions · Completion 25 (`2515:15993`)
- Actions · Completion 26 (`2515:16035`)
- Actions · Completion 27 (`2515:16077`)
- Actions · Completion 28 (`2515:16119`)
- Actions · Completion 29 (`2515:16161`)
- Actions · Completion 30 (`2515:16203`)
- Actions · Completion 31 (`2515:16245`)
- F1b · Actions · completed shown (`2676:17676`)
- Share Q4 · Owner menu (`2685:17895`)
- Share Q4 · Due popover (`2685:17953`)

## 12 · Search and Vidur

Code: `Views/Search/SearchConsoleView.swift`, `Views/Vidur/`

- G1 · Search (`2479:77008`)
- Search · Focused (`2479:68205`)
- G2 · Search results (`2479:77056`)
- Search · Results · Meetings (`2479:68123`)
- Search · Results · Transcripts (`2479:68173`)
- Search · Results · Actions (`2479:68189`)
- Search · No results (`2479:67383`)
- G3 · Vidur (`2479:77094`)
- G4 · Vidur answer (`2479:77139`)
- B6g · Person · a person (`2479:80837`)

## 13 · Profile and settings

Code: `Views/Settings/`

- H1 · Profile (`2479:77191`)
- H5 · Name and title (`2479:79563`)
- H2 · Signature (`2479:79373`)
- H3 · Letterhead and Logo (`2479:79413`)
- H4 · Recordings on This iPhone (`2479:79478`)
- H6 · Test microphone (`2479:79600`)
- H7 · Vidur settings (`2479:79630`)
- H8 · Notifications (`2479:79668`)
- H9 · Apple Calendar (`2479:79706`)
- H11 · Minutes language (`2479:80325`)
- H12 · Contacts (`2479:80356`)
- H13 · Export all minutes (`2479:80394`)
- H14 · Minutes Studio (`2479:80435`)
- H10 · Delete all data (`2479:79745`)
- Menu · Vidur Model (`2479:75241`)
- Menu · Vidur Answer Length (`2479:75250`)
- Menu · Vidur Search Across (`2479:75259`)
- Clear Vidur History · Alert (`2479:75268`)
- Minutes meeting type (`2479:73467`)
- Account (`2479:74877`)
- Workspaces (`2479:74992`)
- Create a workspace (`2479:75025`)
- Switch workspace (`2479:75170`)
- Sign Out · Alert (`2479:75198`)
- Delete account (`2479:75046`)
- Deletion requested (`2479:75079`)

## 14 · Components used by the prototype

Code: `DesignSystem/`, shared components in each feature folder

- Recording dot · blinking (`2479:75533`)
- Empty state · Mic pulse (symbolEffect .breathe + ring) (`2479:75538`)
- Empty state · Actions · Assigned to Me (`2479:75551`)
- Empty state · Actions · Assigned by Me (`2479:75584`)
- Empty state · Actions · None yet (`2479:75617`)
- Empty state · Meetings · Waveform card (`2479:75642`)

## 08b · People in this meeting

Code: `Views/Detail/People/` (`MeetingPeopleScreen`, `MeetingPersonScreen`, `MeetingVoiceSheet`), `Views/Detail/Share/MinutesBeforeShareSheet.swift`, `MinutesCorrectionSheet.swift`; logic in `Services/People/`

- P6 · People in this meeting (`2654:15568`)
- P6c · People · voice named (`2654:15667`)
- P6l · People · silent attendee added (`2654:15762`)
- P6a · Voice · Speaker 6 (`2655:15804`)
- P6b · New guest (`2655:15951`)
- P6k · Add people (`2655:16090`)
- P6h · Merge voices (`2655:16149`)
- P6i · Split voice (`2655:16196`)
- P6d · Person · a person (`2656:16089`)
- P6e · Edit name (`2656:16273`)
- P6f · Attendance menu (`2656:16424`)
- P6g · Assign voice · confirm (`2656:16453`)
- P6j · Not part of meeting · confirm (`2656:16469`)
- P6m · Remove person · blocked (`2656:16480`)
- P6n · Remove lines · confirm (`2656:16491`)
- B7a · Before you share (`2657:16317`)
- P7 · Record · edited after sharing (`2657:16360`)
- P7a · Send correction (`2657:16476`)
- P1b · Record · people updated (`2658:16445`)

## 07b · When something goes wrong

Code: `Views/Recording/RecordingNoticesModifier.swift`, `RecordingNoticeSheet.swift`, `Services/Audio/RecordingConditionsMonitor.swift`, `Views/Navigation/RootView.swift` (R4), `MeetingProcessingView` (R5), `MeetingTranscriptScreen` (R6), R8 "Try instead" in `Views/Vidur/VidurAnswerViews.swift` (`VidurTryInstead`)

- R7 · Recording notice (`2661:16257`)
- R1 · Paused for a call (`2661:16301`)
- R9 · Microphone changed (`2661:16385`)
- R11 · No sound detected (`2661:16469`)
- R2 · Low battery (`2661:16554`)
- R3 · Storage almost full (`2661:16640`)
- R10 · Very short recording (`2661:16726`)
- R4 · Recording saved after the app closed (`2662:16380`)
- R5 · Couldn’t finish the minutes (`2662:16393`)
- R6 · Transcript · unclear passages (`2662:16533`)
- R8 · Vidur couldn’t find it (`2662:16613`)

## 13b · iOS system and dark mode

Code: Dark mode follows the system colours in every screen. S5 is the system share sheet; S6 Send Reminder is `Views/ActionItems/SendReminderSheet.swift`. Widgets (S1, S3) and the Control Center control (S4) need an app extension and are not built; the notification actions (S2) are not built

- D · A2 · Meetings home (dark) (`2665:17329`)
- D · P1 · Meeting record (dark) (`2665:17522`)
- D · F1 · Actions (dark) (`2665:17670`)
- D · G1 · Search (dark) (`2665:17869`)
- D · H1 · Profile (dark) (`2665:18072`)
- S1 · Lock Screen · notifications and widgets (`2666:17329`)
- S2 · Notification · expanded (`2666:17408`)
- S3 · Home Screen widgets (`2666:17504`)
- S4 · Control Center (`2666:17539`)
- S5 · Share sheet · minutes (`2667:17417`)
- S6 · Send Reminder (`2667:17478`)

## 13c · Versions, backup and voice memory

Code: `Views/Detail/MoM/MoMVersionViews.swift` (V0–V3), `Views/Settings/VoicesSettingsView.swift` (M1, M2); iCloud Backup (K1–K3) is not built

- V0 · Signed minutes · More (`2669:17430`)
- V1 · Amend signed minutes (`2669:17447`)
- V2 · Version history (`2669:17458`)
- V3 · Compare versions (`2669:17518`)
- K1 · iCloud Backup (`2671:17480`)
- K2 · Turn off backup (`2671:17541`)
- K3 · Restore on a new iPhone (`2671:17552`)
- M1 · Remember voices? (`2671:17602`)
- M2 · Voices (`2671:17631`)
- M3 · Name speakers · suggested (`2671:17700`)
