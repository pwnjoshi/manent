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


# ------------------------------------------------------------------ extra glyphs
G.update({
 "wifi": '<path d="M9 20c9-8 21-8 30 0M14 26c6-5 14-5 20 0M19 32c3-2 7-2 10 0"/><circle cx="24" cy="37" r="1.8"/>',
 "key": '<circle cx="17" cy="24" r="7"/><path d="M24 24h15M34 24v5M38 24v4"/>',
 "summary": '<path d="M11 12h26M11 19h26M11 26h18M11 33h12"/><path d="M33 30l2 4 4 2-4 2-2 4-2-4-4-2 4-2z"/>',
 "sparkle": '<path d="M24 9l3 9 9 3-9 3-3 9-3-9-9-3 9-3z"/><path d="M35 31l1.5 3.5 3.5 1.5-3.5 1.5-1.5 3.5-1.5-3.5-3.5-1.5 3.5-1.5z"/>',
 "restore": '<path d="M12 24a12 12 0 1 0 4-9"/><path d="M11 10v6h6"/><path d="M24 17v8l5 3"/>',
 "thermo": '<path d="M21 28V12a3 3 0 0 1 6 0v16a6 6 0 1 1-6 0z"/><path d="M24 18v12"/><path d="M32 14h5M32 20h5M32 26h3"/>',
 "nl": '<path d="M10 13h28v18H24l-8 6v-6h-6z"/><path d="M16 19h16M16 25h10"/>',
 "net": '<circle cx="24" cy="24" r="13"/><path d="M11 24h26M24 11c4 4 5 9 5 13s-1 9-5 13M24 11c-4 4-5 9-5 13s1 9 5 13"/>',
})

# ------------------------------------------------------------------ canvas
SHEET_W, SHEET_H = 2460, 1900
el("rectangle", 0, 0, SHEET_W, SHEET_H, strokeColor="#94a3b8", strokeWidth=1, backgroundColor="#ffffff")
image(30, 24, 52, "iphone", INK)
text(96, 22, "Manent — System Architecture", fs=30, color=INK)
text(98, 62, "Offline meeting minutes for iPhone. Recording, transcription, speaker separation, minutes and the Vidur assistant "
     "all run on the device; the network is used only to download open models.", fs=14, color=MUTED)

# ------------------------------------------------------------------ outside actors
user = card(30, 210, "user", C_EXT, "Meeting host", "records · asks", w=150)
attendees = card(2210, 840, "users", C_EXT, "Attendees", "receive minutes")

# ------------------------------------------------------------------ iPhone boundary
group(200, 110, 1960, 1030, "iPhone  ·  iOS 17+  ·  everything inside this boundary stays on the device", INK, "iphone",
      bg="#fbfdff")

# App target: 7 rows
group(230, 160, 250, 680, "Manent app (SwiftUI)", C_APP, "swift")
AY = [210 + 90 * i for i in range(7)]
screens = card(255, AY[0], "screen", C_APP, "Screens", "home · record · minutes")
vms = card(255, AY[1], "layers", C_APP, "View models", "@Observable · MainActor")
shell = card(255, AY[2], "sitemap", C_APP, "App shell", "tabs · router · deep links")
launch = card(255, AY[3], "restore", C_APP, "Launch recovery", "unsaved takes · erase")
design = card(255, AY[4], "palette", C_APP, "Design system", "Dynamic Type tokens")
loc = card(255, AY[5], "globe", C_APP, "Localization", "String Catalog (en)")
diag = card(255, AY[6], "bug", C_RED, "Diagnostics", "Debug + CI IPA only", dashed=True)

# Services: 2 cols x 6 rows
group(520, 160, 480, 590, "App services", C_SVC, "flow")
SX0, SX1 = 540, 780
SY = [210 + 90 * i for i in range(6)]
rec = card(SX0, SY[0], "mic", C_SVC, "Recording", "journal · pre-analysis")
jobs = card(SX1, SY[0], "flow", C_SVC, "Analysis jobs", "AnalysisCoordinator")
capt = card(SX0, SY[1], "captions", C_SVC, "Live captions", "language hub · stitcher")
vidur = card(SX1, SY[1], "chat", C_SVC, "Vidur assistant", "3 tiers · reads meetings")
cal = card(SX0, SY[2], "calendar", C_SVC, "Calendar & tasks", "repeat series · Reminders")
mins = card(SX1, SY[2], "doc", C_SVC, "Minutes & export", "MoM · PDF · share log")
people = card(SX0, SY[3], "speakers", C_SVC, "People & speakers", "voice naming · review")
priv = card(SX1, SY[3], "shield", C_SVC, "Local data", "inbox · erase all · prefs")
perms = card(SX0, SY[4], "key", C_SVC, "Permissions", "mic · speech · calendar")
conn = card(SX1, SY[4], "wifi", C_SVC, "Connectivity", "Wi-Fi / cellular check")
quick = card(SX0, SY[5], "summary", C_SVC, "Quick summary", "NaturalLanguage fallback")
bgsched = card(SX1, SY[5], "clock", C_SVC, "Background analysis", "scheduler · notify")

# Engine: 2 cols x 5 rows
group(1040, 160, 480, 500, "OfflineEngineKit  (Swift package)", C_ENG, "chip")
EX0, EX1 = 1060, 1300
EY = SY
pipe = card(EX0, EY[0], "pipeline", C_ENG, "Analysis pipeline", "chunks · checkpoints")
asr = card(EX1, EY[0], "wave", C_ENG, "Speech recognition", "WhisperKit · Whisper")
llm = card(EX0, EY[1], "chip", C_ENG, "Language model", "llama.cpp · Qwen3 1.7B")
diar = card(EX1, EY[1], "split", C_ENG, "Speaker separation", "FluidAudio · pyannote")
builder = card(EX0, EY[2], "list", C_ENG, "Minutes builder", "evidence-grounded")
vengine = card(EX1, EY[2], "searchdoc", C_ENG, "Vidur engine", "answers cite quotes")
hindi = card(EX0, EY[3], "lang", C_ENG, "Hindi & Hinglish", "extractor · lexicon")
mstore = card(EX1, EY[3], "download", C_ENG, "Model store", "resumable · verified")
guard = card(EX0, EY[4], "thermo", C_ENG, "Device guard", "memory · heat · GPU")

# Storage: 2 cols x 3 rows
group(1560, 160, 480, 320, "On-device storage  (no backup · file protection)", C_STO, "db")
TX0, TX1 = 1580, 1820
sdata = card(TX0, 210, "db", C_STO, "SwiftData store", "versioned schema")
recs = card(TX1, 210, "audiofile", C_STO, "Recordings", "audio takes · photos")
jsons = card(TX0, 300, "json", C_STO, "JSON stores", "jobs · checkpoints · shares")
prefs = card(TX1, 300, "sliders", C_STO, "Settings", "UserDefaults · fixed keys")
models = card(TX0, 390, "cube", C_STO, "Model files", "speech · speakers · LLM")

# Privacy callout under storage
el("rectangle", 1560, 500, 480, 130, strokeColor=C_STO, backgroundColor="#f0fdf4", roundness={"type": 3})
image(1580, 516, 36, "eye", C_STO)
text(1628, 518, "Privacy boundary", fs=16, color=C_STO)
text(1628, 544, "• Audio, transcripts and minutes stay on the phone.\n"
     "• No account, analytics or ads.\n"
     "• Only network use: open model downloads\n  (cellular asks first).", fs=13, color=INK)

# Apple frameworks: 4 cols x 3 rows
group(520, 790, 960, 320, "Apple frameworks (on device)", C_IOS, "apple")
IX = [540, 775, 1010, 1245]
IY = [840, 930, 1020]
f_mic = card(IX[0], IY[0], "mic", C_IOS, "AVFoundation", "microphone · playback")
f_sp = card(IX[1], IY[0], "speech", C_IOS, "Speech", "SFSpeechRecognizer")
f_cam = card(IX[2], IY[0], "camera", C_IOS, "Camera & Photos", "whiteboard shots")
f_share = card(IX[3], IY[0], "share", C_IOS, "Share & Mail", "PDF · text hand-off")
f_ek = card(IX[0], IY[1], "calendar", C_IOS, "EventKit", "Calendar · Reminders")
f_bg = card(IX[1], IY[1], "clock", C_IOS, "Background tasks", "BGProcessingTask")
f_nt = card(IX[2], IY[1], "bell", C_IOS, "Notifications", "minutes ready (local)")
f_lock = card(IX[3], IY[1], "lock", C_IOS, "Data protection", "file protection · no backup")
f_ai = card(IX[0], IY[2], "sparkle", C_IOS, "Apple Intelligence", "optional Vidur model", dashed=False)
f_nl = card(IX[1], IY[2], "nl", C_IOS, "NaturalLanguage", "sentence ranking")
f_net = card(IX[2], IY[2], "net", C_IOS, "Network", "NWPathMonitor")

# Internet
group(2190, 620, 230, 150, "Internet", C_EXT, "cloud", dashed=True)
hf = card(2205, 668, "cloud", C_ENG, "Hugging Face", "open model files")

# ------------------------------------------------------------------ flows
# 1 host -> screens -> view models -> services
arrow(user, screens, [mid(user, "r"), mid(screens, "l")], step=1, step_at=(217, 242))
arrow(screens, vms, [mid(screens, "b"), mid(vms, "t")], color=C_APP, width=1.5)
arrow(vms, None, [mid(vms, "r"), (520, 332)], color=C_APP, width=1.5, step=2, step_at=(500, 332))
# 3 recording saved -> analysis job queued
arrow(rec, jobs, [mid(rec, "r"), mid(jobs, "l")], step=3, step_at=(760, 242))
# 4 job runs the pipeline, which reads the saved audio
arrow(jobs, pipe, [(980, 236), (1060, 236)], step=4, step_at=(1020, 236))
arrow(recs, pipe, [(1920, 210), (1920, 198), (1160, 198), (1160, 210)], color=C_STO, width=1.5,
      style="dashed", label="reads audio", label_at=(1360, 184))
# 5 engine: speech -> speakers -> language model -> minutes builder
arrow(pipe, asr, [mid(pipe, "r"), mid(asr, "l")], color=C_ENG, step=5, step_at=(1280, 242))
arrow(asr, diar, [mid(asr, "b"), mid(diar, "t")], color=C_ENG)
arrow(diar, llm, [mid(diar, "l"), mid(llm, "r")], color=C_ENG)
arrow(llm, builder, [mid(llm, "b"), mid(builder, "t")], color=C_ENG)
arrow(hindi, builder, [mid(hindi, "t"), mid(builder, "b")], color=C_ENG)
arrow(llm, vengine, [(1260, 352), (1280, 352), (1280, 422), (1300, 422)], color=C_ENG, width=1.5)
# 6 results return to the coordinator
arrow(builder, jobs, [(1060, 412), (1030, 412), (1030, 260), (980, 260)], color=C_ENG, step=6, step_at=(1030, 336))
text(1036, 365, "results", fs=11, color=C_ENG)
# 7 coordinator saves transcript, minutes and tasks
arrow(jobs, sdata, [(780, 264), (760, 264), (760, 770), (1540, 770), (1540, 242), (1580, 242)], color=C_STO,
      width=2, step=7, step_at=(1150, 770))
text(1170, 774, "saves transcript · minutes · tasks", fs=11, color=C_STO)
# 8 Vidur question -> Vidur engine
arrow(vidur, vengine, [mid(vidur, "r"), (1008, 332), (1008, 467), (1400, 467), (1400, 454)], color=C_SVC,
      step=8, step_at=(1008, 400))
# model store <-> files and download
arrow(mstore, models, [(1500, 512), (1528, 512), (1528, 422), (1580, 422)], color=C_STO, width=1.5)
arrow(hf, mstore, [mid(hf, "l"), (1420, 700), (1420, 544)], color=C_ENG, style="dashed", width=2,
      label="HTTPS model download (one-time, resumable, Wi-Fi or approved cellular)", label_at=(1590, 704))
# services use Apple frameworks
arrow(None, None, [(640, 750), (640, 790)], color=C_IOS, width=3, both=True)
text(650, 762, "system APIs", fs=11, color=C_IOS)
# 9 share with attendees
arrow(f_share, attendees, [mid(f_share, "r"), mid(attendees, "l")], color=INK, step=9, step_at=(1520, 872))

# ------------------------------------------------------------------ build & delivery
group(200, 1170, 2220, 250, "Build, test & delivery  (three GitHub Actions workflows)", C_DEV, "gearcheck", bg="#f8fafc")
R1, R2 = 1220, 1320
b_pc = card(220, R1, "laptop", C_DEV, "Dev PC (Windows)", "no Swift toolchain")
b_git = card(480, R1, "git", C_DEV, "GitHub · main", "protected · CI required")
b_ci = card(760, R1, "gearcheck", C_DEV, "Build iOS App", "every push · tests · smoke")
b_ipa = card(1040, R1, "package", C_DEV, "Unsigned IPA", "diagnostics on · dSYM")
b_side = card(1320, R1, "usb", C_DEV, "Sideloadly", "re-sign · install")
b_phone = card(1600, R1, "iphone", C_DEV, "Test iPhone 15", "golden-set eval (USB)")
b_eval = card(760, R2, "chart", C_DEV, "Offline evaluation", "manual · simulator")
b_rel = card(1040, R2, "rocket", C_DEV, "Release to TestFlight", "manual · signed archive")
b_tf = card(1320, R2, "apple", C_DEV, "App Store Connect", "TestFlight · no diagnostics")
for a, b in [(b_pc, b_git), (b_git, b_ci), (b_ci, b_ipa), (b_ipa, b_side), (b_side, b_phone), (b_rel, b_tf)]:
    arrow(a, b, [mid(a, "r"), mid(b, "l")], color=C_DEV, width=1.5)
arrow(b_git, b_eval, [(530, 1284), (530, 1352), (760, 1352)], color=C_DEV, width=1.5, style="dashed")
arrow(b_git, b_rel, [(630, 1284), (630, 1402), (1140, 1402), (1140, 1384)], color=C_DEV, width=1.5, style="dashed")
text(1900, 1236, "CI runs on macOS runners (~25 min).\nverify project · Python tests · engine tests\n"
     "Release build · XCTest · launch smoke test.", fs=12, color=MUTED)

# ------------------------------------------------------------------ legend: numbered flow
el("rectangle", 200, 1450, 720, 420, strokeColor="#cbd5e1", roundness={"type": 3})
text(220, 1465, "How a meeting flows", fs=17, color=INK)
steps = [
    "The host starts a meeting on the record screen.",
    "View models drive the app services.",
    "Recording stops: the audio is saved and an analysis job is queued.",
    "The job runs the offline pipeline on the saved audio (resumable).",
    "Speech recognition → speakers → language model → minutes builder.",
    "The pipeline returns grounded results to the coordinator.",
    "The coordinator saves transcript, minutes and tasks on the device.",
    "Vidur answers from saved meetings, then the transcript, then a model.",
    "The host shares the minutes with attendees (Mail or share sheet).",
]
for i, s in enumerate(steps):
    y = 1505 + i * 38
    badge(236, y + 9, i + 1)
    text(262, y, s, fs=13, color=INK)

# key
el("rectangle", 940, 1450, 560, 420, strokeColor="#cbd5e1", roundness={"type": 3})
text(960, 1465, "Key", fs=17, color=INK)
cats = [(C_APP, "swift", "App code (SwiftUI)"), (C_SVC, "flow", "App service"), (C_ENG, "chip", "On-device ML engine"),
        (C_STO, "db", "On-device storage"), (C_IOS, "apple", "Apple framework"), (C_EXT, "user", "People / external"),
        (C_DEV, "gearcheck", "Build & delivery")]
for i, (c, g, lbl) in enumerate(cats):
    image(962, 1502 + i * 40, 28, g, c)
    text(1000, 1506 + i * 40, lbl, fs=13, color=INK)
lines = [(INK, "solid", "Main flow (numbered)"), (C_ENG, "solid", "Inside the engine"),
         (C_STO, "solid", "Writes to device storage"), (C_STO, "dashed", "Reads a stored file"),
         (C_ENG, "dashed", "Network: model download only"), (C_IOS, "solid", "Calls Apple frameworks"),
         (C_DEV, "dashed", "Manual workflow"), (C_RED, "dashed", "Diagnostics builds only (box)")]
for i, (c, st, lbl) in enumerate(lines):
    y = 1515 + i * 40
    el("line", 1230, y, 60, 0, strokeColor=c, strokeStyle=st, strokeWidth=2.5, points=[[0, 0], [60, 0]],
       lastCommittedPoint=None, startArrowhead=None, endArrowhead=None)
    text(1300, y - 9, lbl, fs=13, color=INK)

# notes
el("rectangle", 1520, 1450, 500, 420, strokeColor="#cbd5e1", roundness={"type": 3})
text(1540, 1465, "Engineering notes", fs=17, color=INK)
text(1540, 1500,
     "• Recording is journaled in chunks and pre-analysed\n  while it runs; a crash or call keeps the audio.\n"
     "• Analysis jobs hold a lease and checkpoints, so they\n  pause and resume; iOS continues them in the\n"
     "  background and a local notification opens the\n  meeting (manent:// deep link).\n"
     "• Vidur tiers: saved minutes → transcript search →\n  Apple Intelligence if available, else Qwen.\n"
     "• SwiftData schema is versioned (SchemaV1 + plan);\n  failed saves log error domain + code only.\n"
     "• All text scales with Dynamic Type; strings are\n  localizable (English source).\n"
     "• Diagnostic screens: Debug and CI IPA only.",
     fs=13, color=INK)

# title block
el("rectangle", 2040, 1450, 380, 420, strokeColor=INK, strokeWidth=1.5)
rows = [("Project", "Manent"), ("Drawing", "System architecture · high level"),
        ("Platform", "iOS 17+ · iPhone · SwiftUI · SwiftData"), ("Engine", "OfflineEngineKit (Swift package)"),
        ("Date", "4 Dec 2026")]
for i, (k, v) in enumerate(rows):
    y = 1465 + i * 56
    text(2060, y, k.upper(), fs=10, color=MUTED)
    text(2060, y + 16, v, fs=14, color=INK)
    el("line", 2040, y + 46, 380, 0, strokeColor="#cbd5e1", points=[[0, 0], [380, 0]], lastCommittedPoint=None,
       startArrowhead=None, endArrowhead=None)
text(2060, 1750, "SHEET", fs=10, color=MUTED)
text(2060, 1768, "ARCH-1", fs=40, color=INK)
text(2280, 1835, "Not to scale", fs=10, color=MUTED)

doc = {"type": "excalidraw", "version": 2, "source": "https://excalidraw.com", "elements": els,
       "appState": {"gridSize": 20, "viewBackgroundColor": "#ffffff"}, "files": files}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False)
print(len(els), "elements,", len(files), "icons ->", sys.argv[1])
