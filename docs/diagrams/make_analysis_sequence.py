"""Manent architecture sheet, AWS-diagram style, as an editable Excalidraw file.

Every component is a card (rounded rect + SVG icon tile + label) grouped so it moves as one.
Icons are original line glyphs on a colored tile, embedded as SVG images.
"""
import base64, json, random, sys

random.seed(11)
els, files = [], {}
_n = [0]
FONT = 2  # Helvetica


def nid(p):
    _n[0] += 1
    return f"{p}{_n[0]:04d}"


def el(kind, x, y, w, h, **kw):
    e = {"id": nid(kind[:2]), "type": kind, "x": x, "y": y, "width": w, "height": h, "angle": 0,
         "strokeColor": "#1e1e1e", "backgroundColor": "transparent", "fillStyle": "solid", "strokeWidth": 1,
         "strokeStyle": "solid", "roughness": 0, "opacity": 100, "groupIds": [], "frameId": None, "roundness": None,
         "seed": random.randint(1, 2**31), "version": 1, "versionNonce": random.randint(1, 2**31),
         "isDeleted": False, "boundElements": [], "updated": 1, "link": None, "locked": False}
    e.update(kw)
    els.append(e)
    return e


def tsize(t, fs):
    lines = t.split("\n")
    return max(len(l) for l in lines) * fs * 0.56, len(lines) * fs * 1.25


def text(x, y, t, fs=14, color="#1e1e1e", align="left", groups=None, container=None, valign="top"):
    w, h = tsize(t, fs)
    e = el("text", x, y, w, h, strokeColor=color, text=t, originalText=t, fontSize=fs, fontFamily=FONT,
           textAlign=align, verticalAlign=valign, containerId=container["id"] if container else None,
           lineHeight=1.25, autoResize=True, groupIds=list(groups or []))
    if container:
        container["boundElements"].append({"type": "text", "id": e["id"]})
        e["x"] = container["x"] + (container["width"] - w) / 2
        e["y"] = container["y"] + (container["height"] - h) / 2
    return e


# ------------------------------------------------------------------ icons
G = {
 "user": '<circle cx="24" cy="17" r="6"/><path d="M12 37c1-7 6-10 12-10s11 3 12 10"/>',
 "users": '<circle cx="18" cy="18" r="5"/><path d="M8 35c1-6 5-8 10-8s9 2 10 8"/><circle cx="31" cy="16" r="4"/><path d="M30 25c5 0 9 2 10 8"/>',
 "screen": '<rect x="15" y="9" width="18" height="30" rx="3"/><path d="M21 34h6"/><path d="M19 15h10M19 20h10M19 25h6"/>',
 "layers": '<path d="M24 10l14 7-14 7-14-7z"/><path d="M10 24l14 7 14-7"/><path d="M10 31l14 7 14-7"/>',
 "sitemap": '<rect x="19" y="9" width="10" height="8" rx="1"/><rect x="9" y="31" width="10" height="8" rx="1"/><rect x="29" y="31" width="10" height="8" rx="1"/><path d="M24 17v7M14 31v-7h20v7"/>',
 "palette": '<path d="M24 10c-8 0-14 6-14 13 0 8 6 14 13 14 2 0 3-1 3-3s-2-3 0-5c1-1 3-1 5-1 5 0 7-3 7-6 0-7-6-12-14-12z"/><circle cx="17" cy="22" r="1.6"/><circle cx="22" cy="16" r="1.6"/><circle cx="29" cy="17" r="1.6"/>',
 "globe": '<circle cx="24" cy="24" r="13"/><path d="M11 24h26M24 11c4 4 5 9 5 13s-1 9-5 13c-4-4-5-9-5-13s1-9 5-13z"/>',
 "bug": '<rect x="17" y="17" width="14" height="18" rx="7"/><path d="M20 17c0-3 2-5 4-5s4 2 4 5M17 23h-6M31 23h6M17 30h-6M31 30h6M24 21v14"/>',
 "mic": '<rect x="19" y="9" width="10" height="18" rx="5"/><path d="M14 23c0 6 4 10 10 10s10-4 10-10M24 33v6M19 39h10"/>',
 "flow": '<rect x="9" y="11" width="10" height="8" rx="1"/><rect x="29" y="11" width="10" height="8" rx="1"/><rect x="19" y="29" width="10" height="8" rx="1"/><path d="M19 15h10M34 19v6H24v4M14 19v6h10"/>',
 "captions": '<rect x="9" y="13" width="30" height="22" rx="3"/><path d="M22 21a4 4 0 1 0 0 6M33 21a4 4 0 1 0 0 6"/>',
 "chat": '<path d="M10 14h28v16H22l-7 6v-6h-5z"/><path d="M24 18l1.5 3 3 1.5-3 1.5-1.5 3-1.5-3-3-1.5 3-1.5z"/>',
 "calendar": '<rect x="10" y="12" width="28" height="26" rx="3"/><path d="M10 19h28M17 9v6M31 9v6"/><path d="M16 25h4M22 25h4M28 25h4M16 31h4M22 31h4"/>',
 "doc": '<path d="M14 9h14l7 7v23H14z"/><path d="M28 9v7h7M18 22h12M18 27h12M18 32h8"/>',
 "speakers": '<circle cx="17" cy="19" r="5"/><path d="M8 36c1-6 4-9 9-9s8 3 9 9"/><path d="M31 17c2 2 2 6 0 8M35 14c4 4 4 10 0 14"/>',
 "shield": '<path d="M24 9l13 5v9c0 8-6 13-13 16-7-3-13-8-13-16v-9z"/><path d="M18 24l4 4 8-8"/>',
 "pipeline": '<circle cx="13" cy="24" r="4"/><circle cx="35" cy="24" r="4"/><circle cx="24" cy="13" r="4"/><circle cx="24" cy="35" r="4"/><path d="M16 21l5-5M27 16l5 5M32 27l-5 5M21 32l-5-5"/>',
 "wave": '<path d="M9 24h3M15 18v12M20 13v22M25 17v14M30 11v26M35 19v10M39 24h0"/>',
 "split": '<path d="M9 18c3-5 6-5 9 0s6 5 9 0 6-5 9 0"/><path d="M9 31c3-5 6-5 9 0s6 5 9 0 6-5 9 0"/><path d="M40 18h-1M40 31h-1"/>',
 "chip": '<rect x="15" y="15" width="18" height="18" rx="2"/><rect x="20" y="20" width="8" height="8"/><path d="M19 9v6M24 9v6M29 9v6M19 33v6M24 33v6M29 33v6M9 19h6M9 24h6M9 29h6M33 19h6M33 24h6M33 29h6"/>',
 "list": '<path d="M14 9h20v30H14z"/><path d="M18 16h2M23 16h7M18 22h2M23 22h7M18 28h2M23 28h7M18 34h2M23 34h5"/>',
 "lang": '<rect x="9" y="11" width="18" height="18" rx="2"/><path d="M14 16h8M18 16v8M14 24c3 0 6-3 6-8"/><path d="M27 21h12v16H27z"/><path d="M30 34l3-9 3 9M31 31h4"/>',
 "searchdoc": '<path d="M12 9h14l6 6v10"/><path d="M12 9v28h11M26 9v6h6"/><circle cx="31" cy="31" r="6"/><path d="M35 35l4 4"/>',
 "download": '<path d="M12 28v9h24v-9"/><path d="M24 10v19M17 22l7 7 7-7"/>',
 "db": '<ellipse cx="24" cy="13" rx="12" ry="4"/><path d="M12 13v22c0 2 5 4 12 4s12-2 12-4V13"/><path d="M12 24c0 2 5 4 12 4s12-2 12-4"/>',
 "audiofile": '<path d="M14 9h14l7 7v23H14z"/><path d="M28 9v7h7"/><path d="M19 27v6M23 24v12M27 26v8M31 28v4"/>',
 "json": '<path d="M14 9h14l7 7v23H14z"/><path d="M28 9v7h7"/><path d="M21 22c-2 0-2 1-2 3s-1 2-2 2c1 0 2 0 2 2s0 3 2 3M27 22c2 0 2 1 2 3s1 2 2 2c-1 0-2 0-2 2s0 3-2 3"/>',
 "sliders": '<path d="M12 15h24M12 24h24M12 33h24"/><circle cx="18" cy="15" r="3"/><circle cx="30" cy="24" r="3"/><circle cx="21" cy="33" r="3"/>',
 "cube": '<path d="M24 9l13 7v16l-13 7-13-7V16z"/><path d="M11 16l13 7 13-7M24 23v16"/>',
 "bell": '<path d="M15 32V22c0-6 4-10 9-10s9 4 9 10v10l3 3H12z"/><path d="M21 38c1 2 5 2 6 0"/>',
 "share": '<path d="M16 21h-4v17h24V21h-4"/><path d="M24 9v19M18 15l6-6 6 6"/>',
 "camera": '<path d="M10 17h7l3-4h8l3 4h7v19H10z"/><circle cx="24" cy="26" r="6"/>',
 "clock": '<circle cx="24" cy="25" r="12"/><path d="M24 18v7l5 3"/><path d="M14 12l-3 3M34 12l3 3"/>',
 "lock": '<rect x="13" y="22" width="22" height="16" rx="2"/><path d="M17 22v-5c0-4 3-7 7-7s7 3 7 7v5M24 28v4"/>',
 "speech": '<path d="M10 13h28v18H24l-8 6v-6h-6z"/><path d="M16 22h2M21 19v6M26 17v10M31 20v4"/>',
 "cloud": '<path d="M15 34c-4 0-7-3-7-7s3-7 7-7c1-5 5-8 10-8 6 0 10 4 10 10 3 0 5 3 5 6s-2 6-5 6z"/><path d="M24 22v9M20 27l4 4 4-4"/>',
 "laptop": '<rect x="12" y="13" width="24" height="16" rx="2"/><path d="M8 33h32l-3 4H11z"/>',
 "git": '<circle cx="16" cy="13" r="3"/><circle cx="16" cy="35" r="3"/><circle cx="32" cy="19" r="3"/><path d="M16 16v16M32 22c0 6-5 7-14 11"/>',
 "gearcheck": '<circle cx="24" cy="24" r="7"/><path d="M24 9v5M24 34v5M9 24h5M34 24h5M13 13l4 4M31 31l4 4M35 13l-4 4M17 31l-4 4"/><path d="M21 24l2 2 4-4"/>',
 "package": '<path d="M24 9l14 7v16l-14 7-14-7V16z"/><path d="M10 16l14 7 14-7M24 23v16M17 12.5l14 7"/>',
 "usb": '<path d="M24 9v26M20 13l4-4 4 4M24 22l-7-4v-4M24 28l7-4v-4"/><rect x="15" y="10" width="4" height="4"/><circle cx="31" cy="19" r="2"/><circle cx="24" cy="37" r="3"/>',
 "chart": '<path d="M10 38h28M14 38V26M21 38V18M28 38V22M35 38V12"/>',
 "rocket": '<path d="M24 8c6 5 8 12 6 20h-12c-2-8 0-15 6-20z"/><circle cx="24" cy="19" r="3"/><path d="M18 28l-5 5 6 1M30 28l5 5-6 1M21 32l3 7 3-7"/>',
 "iphone": '<rect x="15" y="8" width="18" height="32" rx="4"/><path d="M21 12h6M22 36h4"/>',
 "swift": '<path d="M12 30c6 6 16 8 24 2 2 2 2 4 3 5 0-4 0-6-2-9 3-7 0-14-6-19 3 6 3 11 1 15-5-3-11-8-15-13 3 5 7 9 11 12-5-2-10-6-14-9 3 6 9 12 15 15-6 3-12 2-17 1z" stroke-width="2"/>',
 "apple": '<rect x="11" y="11" width="26" height="26" rx="6"/><path d="M17 24h14M24 17v14"/>',
 "eye": '<path d="M8 24c4-7 9-10 16-10s12 3 16 10c-4 7-9 10-16 10S12 31 8 24z"/><circle cx="24" cy="24" r="5"/>',
}

ICON_CACHE = {}


def icon_file(glyph, color):
    key = (glyph, color)
    if key in ICON_CACHE:
        return ICON_CACHE[key]
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48">'
           f'<rect width="48" height="48" rx="9" fill="{color}"/>'
           f'<g fill="none" stroke="#ffffff" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round">'
           f'{G[glyph]}</g></svg>')
    fid = f"icon-{glyph}-{color.strip('#')}"
    files[fid] = {"mimeType": "image/svg+xml", "id": fid, "created": 1764806400000,
                  "dataURL": "data:image/svg+xml;base64," + base64.b64encode(svg.encode()).decode()}
    ICON_CACHE[key] = fid
    return fid


def image(x, y, size, glyph, color, groups=None):
    return el("image", x, y, size, size, fileId=icon_file(glyph, color), status="saved", scale=[1, 1],
              crop=None, groupIds=list(groups or []), strokeColor="transparent")


# ------------------------------------------------------------------ palette (AWS-like category colors)
C_APP = "#2563eb"      # app code (blue)
C_SVC = "#7c3aed"      # services (purple)
C_ENG = "#ea580c"      # engine / ML (orange)
C_STO = "#16a34a"      # storage (green)
C_IOS = "#0891b2"      # Apple frameworks (teal)
C_EXT = "#475569"      # people / external (slate)
C_DEV = "#334155"      # build (dark slate)
C_RED = "#dc2626"
INK = "#1e293b"
MUTED = "#64748b"

CARD_W, CARD_H = 200, 64


def card(x, y, glyph, color, title, sub="", dashed=False, w=CARD_W):
    gid = nid("g")
    r = el("rectangle", x, y, w, CARD_H, strokeColor="#cbd5e1" if not dashed else C_RED, backgroundColor="#ffffff",
           roundness={"type": 3}, groupIds=[gid], strokeStyle="dashed" if dashed else "solid")
    image(x + 10, y + 10, 44, glyph, color, groups=[gid])
    text(x + 64, y + (13 if sub else 22), title, fs=14, color=INK, groups=[gid])
    if sub:
        text(x + 64, y + 33, sub, fs=11, color=MUTED, groups=[gid])
    return r


def group(x, y, w, h, title, color, glyph, dashed=False, bg="transparent", label_right=False):
    gid = nid("G")
    r = el("rectangle", x, y, w, h, strokeColor=color, backgroundColor=bg, strokeWidth=2 if not dashed else 1.5,
           strokeStyle="dashed" if dashed else "solid", groupIds=[], roundness=None)
    tag = image(x, y, 30, glyph, color)
    tx = x + 38
    text(tx, y + 6, title, fs=15, color=color)
    return r


def badge(x, y, n):
    c = el("ellipse", x - 13, y - 13, 26, 26, strokeColor=INK, backgroundColor=INK)
    text(0, 0, str(n), fs=14, color="#ffffff", container=c, align="center", valign="middle")
    return c


def arrow(a, b, pts, color=INK, style="solid", width=2, both=False, label=None, label_at=None, step=None, step_at=None):
    sx, sy = pts[0]
    rel = [[px - sx, py - sy] for px, py in pts]
    xs, ys = [p[0] for p in rel], [p[1] for p in rel]
    e = el("arrow", sx, sy, max(xs) - min(xs), max(ys) - min(ys), strokeColor=color, strokeStyle=style,
           strokeWidth=width, points=rel, lastCommittedPoint=None,
           startBinding={"elementId": a["id"], "focus": 0, "gap": 2} if a else None,
           endBinding={"elementId": b["id"], "focus": 0, "gap": 2} if b else None,
           startArrowhead="arrow" if both else None, endArrowhead="arrow", elbowed=False)
    if a:
        a["boundElements"].append({"type": "arrow", "id": e["id"]})
    if b:
        b["boundElements"].append({"type": "arrow", "id": e["id"]})
    if label:
        text(label_at[0], label_at[1], label, fs=11, color=MUTED if color == INK else color)
    if step is not None:
        badge(step_at[0], step_at[1], step)
    return e


def mid(r, side):
    x, y, w, h = r["x"], r["y"], r["width"], r["height"]
    return {"l": (x, y + h / 2), "r": (x + w, y + h / 2), "t": (x + w / 2, y), "b": (x + w / 2, y + h)}[side]


# ------------------------------------------------------------------ recording flow: sequence diagram (low level)
G.update({
 "restore": '<path d="M12 24a12 12 0 1 0 4-9"/><path d="M11 10v6h6"/><path d="M24 17v8l5 3"/>',
})

LANE_W = 205
X0 = 150
P = [  # key, title, subtitle, glyph, color
    ("host", "Meeting host", "person", "user", C_EXT),
    ("proc", "Processing screen", "MeetingProcessingView", "screen", C_APP),
    ("vm", "View model", "ProcessingPipelineVM", "layers", C_APP),
    ("run", "Background run", "ContinuedAnalysisRun", "clock", C_SVC),
    ("coord", "Analysis jobs", "AnalysisCoordinator", "flow", C_SVC),
    ("jobs", "Job store", "AnalysisJobStore", "json", C_STO),
    ("mstore", "Model store", "OfflineModelStore", "download", C_ENG),
    ("hf", "Hugging Face", "open model files", "cloud", C_ENG),
    ("pipe", "Analysis pipeline", "MeetingAnalysisPipeline", "pipeline", C_ENG),
    ("asr", "Speech recognition", "WhisperKit", "wave", C_ENG),
    ("diar", "Speaker separation", "FluidAudio", "split", C_ENG),
    ("llm", "Language model", "llama.cpp · Qwen3", "chip", C_ENG),
    ("store", "SwiftData", "Meeting record", "db", C_STO),
]
LX = {k: X0 + i * LANE_W for i, (k, *_) in enumerate(P)}
TOP = 190
ROW = 30

S = []
def phase(t): S.append(("phase", t))
def m(a, b, t): S.append(("msg", a, b, t, "call"))
def r(a, b, t): S.append(("msg", a, b, t, "ret"))
def me(a, t): S.append(("self", a, t))
def begin(kind, title, lo, hi): S.append(("begin", kind, title, lo, hi))
def orelse(t): S.append(("else", t))
def end(): S.append(("end",))
def note(a, t, lines=2): S.append(("note", a, t, lines))

phase("A · Prepare the job and the models")
m("host", "proc", "recording finished (auto-start) or tap Write minutes")
m("proc", "run", "ContinuedAnalysisRun.start(meetingID, work) — one run at a time")
m("run", "vm", "prepareForProduction(context:settings:)")
m("vm", "coord", "prepare(meetingID:languageCode:model:)")
m("coord", "store", "fetch Meeting · audio file")
me("coord", "check audio is readable · source fingerprint")
m("coord", "jobs", "upsert job (queued) — kept if the fingerprint matches")
m("vm", "coord", "modelStatus(meetingID:model:)")
m("coord", "mstore", "readiness: whisper-large · diarization · Qwen3")
r("mstore", "vm", "missing or damaged models")
begin("opt", "models are missing", "proc", "hf")
me("proc", "DownloadAccessPolicy: Wi-Fi, or ask before cellular")
m("vm", "coord", "downloadAndVerify(meetingID:model:)")
m("coord", "mstore", "download the missing models")
m("mstore", "hf", "HTTPS range requests (resumable)")
r("hf", "mstore", "model bytes · checksums verified")
r("mstore", "vm", "byte-weighted progress")
end()
begin("opt", "name the voices first (speakers only)", "vm", "store")
m("vm", "coord", "run(stopAfterSpeakers: true)")
m("coord", "store", "analysisState = speakerReview · jobs.transition(.speakerReview)")
r("vm", "proc", "show Name Speakers")
end()
phase("B · Transcribe and separate speakers")
m("vm", "coord", "run(meetingID, owner: .foreground)")
m("coord", "jobs", "claim(meetingID) — lease, one owner at a time")
m("coord", "store", "reviewed turns · live-caption evidence · attendees · agenda")
m("coord", "pipe", "pipeline.run(audio, date, language, participants, agenda, captions)")
me("pipe", "resume the saved checkpoint if the source signature matches")
me("pipe", "checkConditions(): cancelled? iPhone too warm?")
r("pipe", "coord", "progress(.transcription)")
m("coord", "jobs", "transition(stage: .transcription)")
m("pipe", "asr", "transcribe windows not already done during recording")
r("asr", "pipe", "timed transcript turns")
me("pipe", "re-check caption disagreements · save checkpoint (speakers)")
r("pipe", "coord", "progress(.speakers)")
m("coord", "store", "commit the transcript checkpoint")
m("pipe", "diar", "diarizeWithEmbeddings(audio)")
r("diar", "pipe", "speaker spans + voice embeddings")
me("pipe", "assign speakers to turns · save checkpoint (analysis)")
phase("C · Write the minutes")
r("pipe", "coord", "progress(.analysis)")
begin("opt", "Hindi turns", "pipe", "llm")
m("pipe", "llm", "translate Hindi turns to English (once, saved)")
end()
begin("loop", "every transcript chunk not yet analysed", "pipe", "llm")
me("pipe", "reuse the chunk if it was pre-analysed during recording")
m("pipe", "llm", "analyze(chunk) → discussion · decisions · tasks")
r("llm", "pipe", "JSON result (unusable → transcript rules)")
me("pipe", "map evidence back to the spoken words · save checkpoint")
end()
m("pipe", "llm", "task finding · minutes-style discussion · overview")
r("pipe", "coord", "checkpoint: turns · speakers · analysis")
me("coord", "name known voices · rebuild the transcript")
me("coord", "MeetingAnalysisReducer.reduce → overview · points · decisions · tasks")
m("coord", "store", "update Summary, tasks and agenda · save()")
m("coord", "jobs", "complete(lease)")
r("coord", "vm", "job record")
r("vm", "proc", "onNavigateToDetail → the meeting record")
phase("D · Pause, failure and the background")
begin("alt", "cancelled: Pause, Stop in the Live Activity, or too warm", "coord", "store")
m("coord", "store", "commit transcript checkpoint · analysisState = paused")
m("coord", "jobs", "pause(lease)")
orelse("any other error")
m("coord", "jobs", "fail(lease, stable failure code) — logged as a code only")
m("coord", "store", "analysisState = failed (audio is kept)")
end()
begin("opt", "the app goes to the background", "run", "llm")
me("run", "iOS 26: continued-processing task + Live Activity")
m("run", "llm", "no GPU in the background → model reloads on CPU / Neural Engine")
end()
begin("opt", "iOS ends the run before it finishes", "host", "coord")
m("run", "coord", "BGProcessingTask: run(owner: .background) from the queued job")
me("coord", "pipeline resumes from the last saved stage or chunk")
r("run", "host", "local notification “minutes ready” → opens the meeting")
end()
note("jobs", "A checkpoint is keyed to the audio, settings and\nmodels: a new recording starts over, else it resumes.")

# ------------------------------------------------------------------ layout pass
rows = []
y = TOP + 120
num = 0
stack = []
frames = []
phases = []
notes = []
for item in S:
    kind = item[0]
    if kind == "phase":
        y += 18
        phases.append((y, item[1]))
        y += 40
    elif kind == "msg":
        num += 1
        rows.append(("msg", y, item, num))
        y += ROW
    elif kind == "self":
        num += 1
        rows.append(("self", y, item, num))
        y += ROW + 10
    elif kind == "begin":
        y += 6
        stack.append({"kind": item[1], "title": item[2], "lo": item[3], "hi": item[4], "y0": y,
                      "depth": len(stack), "elses": []})
        y += 30
    elif kind == "else":
        stack[-1]["elses"].append((y, item[1]))
        y += 26
    elif kind == "end":
        f = stack.pop()
        f["y1"] = y + 4
        frames.append(f)
        y += 14
    elif kind == "note":
        notes.append((y, item[1], item[2]))
        y += 60
BOTTOM = y + 30

W = LX[P[-1][0]] + 170
H = BOTTOM + 380
el("rectangle", 0, 0, W, H, strokeColor="#94a3b8", backgroundColor="#ffffff")
image(30, 24, 52, "pipeline", C_ENG)
text(96, 22, "Analysis flow — sequence diagram (low level)", fs=30, color=INK)
text(98, 62, "From the processing screen to saved minutes, with model downloads, checkpoints, pause and background runs. Names are the real types and "
     "methods in Manent/ and OfflineEngineKit/.", fs=14, color=MUTED)

# phase bands
for py, title in phases:
    el("rectangle", 40, py, W - 80, 30, strokeColor="transparent", backgroundColor="#f1f5f9")
    text(56, py + 6, title, fs=15, color=INK)

# lifelines + headers
for k, title, sub, glyph, color in P:
    cx = LX[k]
    card(cx - 100, TOP, glyph, color, title, sub)
    el("line", cx, TOP + 64, 0, BOTTOM - TOP - 64, strokeColor="#94a3b8", strokeStyle="dashed", strokeWidth=1,
       points=[[0, 0], [0, BOTTOM - TOP - 64]], lastCommittedPoint=None, startArrowhead=None, endArrowhead=None)
    card(cx - 100, BOTTOM, glyph, color, title, sub)

# frames (drawn before messages so arrows sit on top)
FRAME_COL = {"alt": "#7c3aed", "loop": "#0891b2", "opt": "#ea580c"}
for f in frames:
    pad = 96 - f["depth"] * 8
    x0 = LX[f["lo"]] - pad
    x1 = LX[f["hi"]] + pad
    col = FRAME_COL[f["kind"]]
    el("rectangle", x0, f["y0"], x1 - x0, f["y1"] - f["y0"], strokeColor=col, strokeWidth=1.5,
       backgroundColor="transparent")
    tab = el("rectangle", x0, f["y0"], 52, 22, strokeColor=col, backgroundColor=col)
    text(0, 0, f["kind"], fs=13, color="#ffffff", container=tab, align="center", valign="middle")
    text(x0 + 60, f["y0"] + 4, f"[{f['title']}]", fs=13, color=col)
    for ey, et in f["elses"]:
        el("line", x0, ey, x1 - x0, 0, strokeColor=col, strokeStyle="dashed", points=[[0, 0], [x1 - x0, 0]],
           lastCommittedPoint=None, startArrowhead=None, endArrowhead=None)
        text(x0 + 8, ey + 4, f"[{et}]", fs=13, color=col)

# messages
for kind, y, item, n in rows:
    if kind == "msg":
        _, a, b, label, style = item
        xa, xb = LX[a], LX[b]
        d = 1 if xb > xa else -1
        sx, ex = xa + 4 * d, xb - 4 * d
        el("arrow", sx, y + 18, abs(ex - sx), 0, strokeColor=INK if style == "call" else "#475569",
           strokeStyle="solid" if style == "call" else "dashed", strokeWidth=1.5,
           points=[[0, 0], [ex - sx, 0]], lastCommittedPoint=None, startBinding=None, endBinding=None,
           startArrowhead=None, endArrowhead="triangle" if style == "call" else "arrow", elbowed=False)
        lab = f"{n}. {label}"
        w, _ = tsize(lab, 12)
        lx = min(xa, xb) + (abs(xb - xa) - w) / 2
        text(max(lx, min(xa, xb) + 6) if w < abs(xb - xa) else min(xa, xb) + 8, y, lab, fs=12,
             color=INK if style == "call" else "#475569")
    else:
        _, a, label = item
        x = LX[a]
        el("arrow", x + 4, y + 8, 36, 18, strokeColor=INK, strokeWidth=1.5,
           points=[[0, 0], [36, 0], [36, 18], [2, 18]], lastCommittedPoint=None, startBinding=None,
           endBinding=None, startArrowhead=None, endArrowhead="triangle", elbowed=False)
        lab = f"{n}. {label}"
        if a == P[-1][0]:
            w, _ = tsize(lab, 12)
            text(x - 12 - w, y + 9, lab, fs=12, color=INK)
        else:
            text(x + 48, y + 9, lab, fs=12, color=INK)

# notes
for ny, a, t in notes:
    x = LX[a] - 100
    el("rectangle", x, ny, 300, 50, strokeColor="#ca8a04", backgroundColor="#fefce8", roundness={"type": 3})
    text(x + 10, ny + 7, t, fs=12, color=INK)

# ------------------------------------------------------------------ footer: key, notes, title block
fy = BOTTOM + 100
el("rectangle", 40, fy, 760, 250, strokeColor="#cbd5e1", roundness={"type": 3})
text(60, fy + 14, "Key", fs=17, color=INK)
el("arrow", 60, fy + 62, 90, 0, strokeColor=INK, strokeWidth=1.5, points=[[0, 0], [90, 0]], lastCommittedPoint=None,
   startBinding=None, endBinding=None, startArrowhead=None, endArrowhead="triangle", elbowed=False)
text(166, fy + 52, "Call or command (numbered in order)", fs=13, color=INK)
el("arrow", 60, fy + 100, 90, 0, strokeColor="#475569", strokeStyle="dashed", strokeWidth=1.5,
   points=[[0, 0], [90, 0]], lastCommittedPoint=None, startBinding=None, endBinding=None, startArrowhead=None,
   endArrowhead="arrow", elbowed=False)
text(166, fy + 90, "Return value, stream event or callback", fs=13, color=INK)
el("arrow", 64, fy + 130, 36, 18, strokeColor=INK, strokeWidth=1.5, points=[[0, 0], [36, 0], [36, 18], [2, 18]],
   lastCommittedPoint=None, startBinding=None, endBinding=None, startArrowhead=None, endArrowhead="triangle",
   elbowed=False)
text(166, fy + 132, "Work inside one object (state change)", fs=13, color=INK)
for i, (k, desc) in enumerate([("loop", "repeats for each item"), ("alt", "one branch or the other"),
                               ("opt", "only if it happens")]):
    tab = el("rectangle", 470, fy + 52 + i * 40, 52, 22, strokeColor=FRAME_COL[k], backgroundColor=FRAME_COL[k])
    text(0, 0, k, fs=13, color="#ffffff", container=tab, align="center", valign="middle")
    text(532, fy + 54 + i * 40, desc, fs=13, color=INK)

el("rectangle", 830, fy, 1240, 250, strokeColor="#cbd5e1", roundness={"type": 3})
text(850, fy + 14, "Why it is built this way", fs=17, color=INK)
text(850, fy + 48, "• One analysis runs at a time: each stage needs most of the iPhone's memory, and the job lease stops a foreground\n  and a background run from analysing the same meeting.\n• Every stage, and every analysed chunk, is saved in a checkpoint, so Pause, a crash or heat resumes where it stopped.\n• Chunks analysed during recording are reused; one unusable model answer falls back to the transcript rules\n  instead of failing the whole meeting.\n• Minutes keep only points with transcript evidence. Models download once, resumable and verified;\n  no meeting content ever leaves the phone.", fs=13, color=INK)

tx = W - 420
el("rectangle", tx, fy, 380, 250, strokeColor=INK, strokeWidth=1.5)
for i, (k, v) in enumerate([("Project", "Manent"), ("Drawing", "Analysis flow · low level"),
                            ("Related", "ARCH-1 · SEQ-1 recording flow")]):
    yy = fy + 14 + i * 52
    text(tx + 20, yy, k.upper(), fs=10, color=MUTED)
    text(tx + 20, yy + 16, v, fs=14, color=INK)
text(tx + 20, fy + 170, "SHEET", fs=10, color=MUTED)
text(tx + 20, fy + 188, "SEQ-2", fs=36, color=INK)

doc = {"type": "excalidraw", "version": 2, "source": "https://excalidraw.com", "elements": els,
       "appState": {"gridSize": 20, "viewBackgroundColor": "#ffffff"}, "files": files}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False)
print(len(els), "elements ->", sys.argv[1], "size", W, H)
