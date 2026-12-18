"""Score Manent's two task steps on synthetic meetings with the real on-device model, on a PC.

    python Scripts/task_eval/task_steps_eval.py --llama-dir <llama.cpp b12491 folder> --model <model.gguf> [--merge]

Needs llama.cpp release b12491 (the version the app links, see Scripts/prepare_llama.sh) and the app's model file
(Qwen3-1.7B Q4_K_M, sha256 in OfflineEngineKit/Sources/OfflineEngineKit/Resources/models.json). The prompts are read
from LocalLanguageModel.swift, so the score always reflects what ships. The code checks mirror
MeetingAnalysisReducer (acknowledgements, information questions, a name opening the line); keep them in step.
synthetic_meetings.json holds invented meetings only. Never add recorded meeting text here.
Prints step-1 and final precision/recall, owner accuracy and every mistake.
"""
import argparse, json, os, re, subprocess, sys, time
sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ARGS = argparse.ArgumentParser()
ARGS.add_argument("--llama-dir", required=True)
ARGS.add_argument("--model", required=True)
ARGS.add_argument("--merge", action="store_true", help="join same-speaker fragments that do not end a sentence")
ARGS.add_argument("--only", help="comma-separated meeting ids")
ARGS.add_argument("--max-lines", type=int, default=8, help="step-1 window size (app: TaskFindingPlanner.maxLinesPerWindow)")
ARGS.add_argument("--any-case", action="store_true", help="let step 1 answer Yes/No as well as yes/no")
ARGS.add_argument("--data", help="meetings file in the same format (default: synthetic_meetings.json)")
A = ARGS.parse_args()
LLAMA, MODEL = A.llama_dir, A.model
WORK = os.path.join(ROOT, "build", "task_eval"); os.makedirs(WORK, exist_ok=True)
DATA = json.load(open(A.data or os.path.join(os.path.dirname(os.path.abspath(__file__)), "synthetic_meetings.json"), encoding="utf-8"))
ONLY = A.only

def _system_prompt(func):
    src = open(os.path.join(ROOT, "OfflineEngineKit", "Sources", "OfflineEngineKit", "Model", "LocalLanguageModel.swift"), encoding="utf-8").read()
    body = src[src.index("func " + func):]
    lit = body[body.index('"""') + 3:]
    lit = lit[:lit.index("<|im_end|>")]
    text = "\n".join(line[8:] for line in lit.split("\n"))
    return text.split("<|im_start|>system\n", 1)[1]

class P:
    STEP1 = _system_prompt("markTaskLines")
    STEP2 = _system_prompt("reviewTaskLine").replace("\\(encodedNames)", "NAMES")

TIMES = []
def run(prompt, grammar, n, tag):
    pf = os.path.join(WORK, f"te_{tag}.txt"); gf = os.path.join(WORK, f"te_{tag}.gbnf")
    open(pf, "w", encoding="utf-8", newline="").write(prompt)
    open(gf, "w", encoding="utf-8", newline="").write(grammar)
    t0 = time.time()
    p = subprocess.run([os.path.join(LLAMA, "llama-completion.exe"), "-m", MODEL, "-f", pf, "--grammar-file", gf,
                        "-n", str(n), "--temp", "0", "--top-k", "1", "-c", "2048", "--no-display-prompt",
                        "--simple-io", "-no-cnv", "--no-escape"],
                       capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=900)
    TIMES.append(time.time() - t0)
    return p.stdout.replace("[end of text]", "").strip()

def chat(system, user):
    return (f"<|im_start|>system\n{system}<|im_end|>\n<|im_start|>user\n{user}<|im_end|>\n"
            "<|im_start|>assistant\n<think>\n\n</think>\n\n")

def verdict_grammar(n):
    items = ' "," ws '.join(f'"\\"L{k}\\":" ws verdict' for k in range(1, n + 1))
    verdict = '"\\"yes\\"" | "\\"no\\""' + (' | "\\"Yes\\"" | "\\"No\\""' if A.any_case else "")
    return f'root ::= "{{" ws {items} ws "}}"\nverdict ::= {verdict}\nws ::= [ \\t\\n\\r]?\n'

KINDS = ["assignment", "promise", "report", "question", "summary", "scheduling", "other"]
def review_grammar(names):
    owners = " | ".join(f'"\\"{n}\\""' for n in names) + ' | "null"'
    kinds = " | ".join(f'"\\"{k}\\""' for k in KINDS)
    return ('root ::= "{" ws "\\"kind\\":" ws kind "," ws "\\"title\\":" ws title "," ws "\\"owner\\":" ws owner ws "}"\n'
            f"kind ::= {kinds}\nowner ::= {owners}\n"
            'title ::= "\\"" char{1,80} "\\""\nchar ::= [^\\x22\\\\\\x00-\\x1F]\nws ::= [ \\t\\n\\r]?\n')

def tag(speaker):
    d = "".join(c for c in speaker if c.isdigit())
    return f"Speaker {d}" if d else speaker

def owner_ok(label, owner):
    options = re.split(r"[|+]", label.lstrip("~"))
    return (owner or "?") in options

tot = {"s1_tp": 0, "s1_fp": 0, "s1_fn": 0, "tp": 0, "fp": 0, "fn": 0, "own_ok": 0}
errors = []
for m in DATA["meetings"]:
    if ONLY and m["id"] not in ONLY.split(","): continue
    rows = [list(r) for r in m["lines"]]
    if A.merge:
        # Join a same-speaker continuation when the previous piece does not end a sentence.
        merged = []
        for s, t, l in rows:
            if merged and merged[-1][0] == s and not re.search(r"[.!?]\s*$", merged[-1][1]):
                prev = merged[-1]
                prev[1] = prev[1].rstrip() + " " + t
                if prev[2] is None or (prev[2].startswith("~") and l and not l.startswith("~")): prev[2] = l if l else prev[2]
            else:
                merged.append([s, t, l])
        rows = merged
    lines = [f"[{tag(s)}] {t}" for s, t, _ in rows]
    labels = [l for _, _, l in rows]
    marked = []
    # Windows as TaskFindingPlanner.windows builds them: at most 30 lines and 1,700 prompt bytes.
    ranges, start, size = [], 0, 0
    for k, l in enumerate(lines):
        b = len(l.encode("utf-8")) + 6
        if k > start and (size + b > 1700 or k - start >= A.max_lines): ranges.append((start, k)); start, size = k, 0
        size += b
    if start < len(lines): ranges.append((start, len(lines)))
    for start, end in ranges:
        window = lines[start:end]
        numbered = "\n".join(f"L{k+1} {l}" for k, l in enumerate(window))
        out = run(chat(P.STEP1, numbered), verdict_grammar(len(window)), 12 * len(window) + 24, f"{m['id']}_s1_{start}")
        try: v = json.loads(out)
        except Exception: errors.append(f"{m['id']}: step1 parse fail {out[:80]}"); continue
        marked += [start + k for k in range(len(window)) if str(v.get(f"L{k+1}", "")).lower() == "yes"]
    for i, label in enumerate(labels):
        is_line = label is not None
        if i in marked and is_line: tot["s1_tp"] += 1
        elif i in marked: tot["s1_fp"] += 1; errors.append(f"{m['id']} L{i+1} step1 FALSE YES: {lines[i]}")
        elif is_line: tot["s1_fn"] += 1; errors.append(f"{m['id']} L{i+1} step1 MISSED: {lines[i]}")
    kept = {}
    system2 = P.STEP2.replace("NAMES", json.dumps(m["names"]))
    for i in marked:
        before = "\n".join(lines[max(0, i - 6):i]) or "(none)"
        after = "\n".join(lines[i + 1:i + 4]) or "(none)"
        out = run(chat(system2, f"Earlier lines:\n{before}\nMarked line:\n{lines[i]}\nLater lines:\n{after}"),
                  review_grammar(m["names"]), 72, f"{m['id']}_s2_{i}")
        try: a = json.loads(out)
        except Exception: errors.append(f"{m['id']}: step2 parse fail {out[:80]}"); continue
        text = lines[i].split("] ", 1)[1]
        if True:  # code checks, as in MeetingAnalysisReducer
            words = re.findall(r"[\w']+", text.lower())
            # 1. A name that opens the line (a vocative) is the owner.
            for name in m["names"]:
                if re.match(r"^(?:(?:and|so|okay|ok|now|then)[, ]+)?" + name + r"\b\s*,", text, re.I) or \
                   re.match(r"^(?:(?:and|so|okay|ok|now|then)[, ]+)?" + name + r"\s+(?:will|should|is going to|to)\b", text, re.I):
                    a["owner"] = name
            # 1b. Exactly one person named in the line itself (not as "with X" / "to X") is the owner.
            named = {n for n in m["names"] if re.search(r"(?<!\bwith )(?<!\bto )(?<!\bfrom )(?<!\babout )(?<!\bby )\b" + re.escape(n) + r"\b", text, re.I)}
            if len(named) == 1:
                a["owner"] = named.pop()
            # 2. A short acknowledgement accepts the request before it; it is not a new task.
            ack = {"yes", "yeah", "sure", "okay", "ok", "haan", "han", "theek", "thik", "ji", "will", "done", "fine"}
            if len(words) <= 6 and words and words[0] in ack and "please" not in words and "you" not in words:
                a["kind"] = "acknowledgement"
            # 3. A question is a task only when it asks someone to do something.
            untagged = re.sub(r"[,\s]+(?:right|okay|ok|na|no|theek hai|thik hai|yeah)\s*\?\s*$", ".", text.rstrip(), flags=re.I)
            if untagged.endswith("?") and not re.search(r"\b(?:can|could|will|would)\s+you\b|\bplease\b", text, re.I):
                a["kind"] = "question"
        if a["kind"] in ("assignment", "promise"): kept[i] = a
        elif labels[i] and not labels[i].startswith("~"):
            errors.append(f"{m['id']} L{i+1} step2 DROPPED as {a['kind']}: {lines[i]}")
    for i, label in enumerate(labels):
        final = label is not None and not label.startswith("~")
        if i in kept and final:
            tot["tp"] += 1
            if owner_ok(label, kept[i]["owner"]): tot["own_ok"] += 1
            else: errors.append(f"{m['id']} L{i+1} WRONG OWNER {kept[i]['owner']} (want {label}): {lines[i]}")
        elif i in kept:
            tot["fp"] += 1; errors.append(f"{m['id']} L{i+1} FALSE TASK ({kept[i]['kind']}, {kept[i]['title']!r}): {lines[i]}")
        elif final:
            tot["fn"] += 1

def ratio(a, b): return a / b if b else 1.0
print(f"step1  precision={ratio(tot['s1_tp'], tot['s1_tp']+tot['s1_fp']):.2f} recall={ratio(tot['s1_tp'], tot['s1_tp']+tot['s1_fn']):.2f}")
print(f"final  precision={ratio(tot['tp'], tot['tp']+tot['fp']):.2f} recall={ratio(tot['tp'], tot['tp']+tot['fn']):.2f} "
      f"owner_acc={ratio(tot['own_ok'], tot['tp']):.2f}  (tp={tot['tp']} fp={tot['fp']} fn={tot['fn']})")
print(f"model calls={len(TIMES)} seconds={sum(TIMES):.0f}")
print("\n".join(errors))
