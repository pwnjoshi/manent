"""Score Manent's minutes summary pass on invented fact sets with the real on-device model, on a PC.

    python -X utf8 Scripts/task_eval/summary_eval.py --llama-dir <llama.cpp b12491 folder> --model <model.gguf>
    python -X utf8 Scripts/task_eval/summary_eval.py --llama-dir ... --model ... --only vendor-choice,actions-only

Needs llama.cpp release b12491 (the version the app links, see Scripts/prepare_llama.sh) and the app's model file
(Qwen3-1.7B Q4_K_M, sha256 in OfflineEngineKit/Sources/OfflineEngineKit/Resources/models.json).

What it measures, for each case in summary_facts.json:
  * the paragraph the model writes from the facts (the prompt is read from LocalLanguageModel.writeSummary and the
    grammar from Resources/summary.gbnf, so the score always reflects what ships);
  * which sentences survive the checks, mirrored from MinutesSummaryWriter.verify (keep the two in step);
  * whether the app would use the paragraph at all (its first sentence must survive);
  * expected words that are present and forbidden words that appear.
summary_facts.json holds invented meetings only. Never add recorded meeting text here.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ENGINE = os.path.join(ROOT, "OfflineEngineKit", "Sources", "OfflineEngineKit")
WORK = os.path.join(ROOT, "build", "summary_eval")


def system_prompt():
    """The system text of LocalLanguageModel.writeSummary, exactly as the app sends it."""
    source = open(os.path.join(ENGINE, "Model", "LocalLanguageModel.swift"), encoding="utf-8").read()
    body = source[source.index("func writeSummary"):]
    literal = body[body.index('"""') + 3:]
    literal = literal[:literal.index("<|im_end|>")]
    text = "\n".join(line[8:] for line in literal.split("\n"))
    return text.split("<|im_start|>system\n", 1)[1]


def prompt_for(facts):
    order = ["people", "topics", "discussion", "decisions", "followUp", "open"]
    shaped = {key: facts[key] for key in order if facts.get(key)}
    data = json.dumps(shaped, ensure_ascii=False, separators=(",", ":")).replace("<|", "<​|")
    return (f"<|im_start|>system\n{system_prompt()}<|im_end|>\n<|im_start|>user\n{data}<|im_end|>\n"
            "<|im_start|>assistant\n<think>\n\n</think>\n\n")


# ---- Mirror of MinutesSummaryWriter.verify (Swift). Keep in step. ----
ABSENCE = re.compile(r"(?i)\b(?:did not (?:leave|make|reach|specify|mention)|no (?:open|further|other|specific) "
                     r"(?:items|issues|questions|decisions|details)|were not (?:specified|mentioned))\b")
GENDERED = re.compile(r"(?i)\b(?:he|she|him|his|her|hers|himself|herself)\b")
META = re.compile(r"(?i)\b(?:these facts|the facts|the minutes|action list|action items?|json|transcript)\b")
DECISION = re.compile(r"(?i)(?<!not )(?<!n't )(?<!not yet )\b(?:decid\w*|decision\w*|agree\w*|resolv\w*|approv\w*|finali[sz]\w*)\b")
VAGUE = re.compile(r"(?i)\b(?:each individual|every individual|individual tasks|the necessary tasks|necessary steps|"
                   r"various tasks|specific tasks|with the goal of|clear division|all necessary|ensure that all|"
                   r"each participant|every participant)\b")
CALENDAR = {"monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february",
            "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
            "today", "tomorrow", "yesterday", "tonight", "week", "month", "year"}
COMMON = {"the", "a", "an", "it", "they", "this", "these", "there", "follow", "follow-up", "next", "work", "meeting",
          "members", "team", "participants", "attendees", "discussion", "decisions", "in", "on", "at", "for", "with",
          "after", "before", "during", "finally", "also", "both", "all", "open", "remaining", "i", "and", "but"}


def split_sentences(text):
    sentences, current = [], ""
    for index, char in enumerate(text):
        current += char
        if char not in ".!?":
            continue
        nxt = index + 1
        if nxt >= len(text) or (text[nxt] == " " and nxt + 1 < len(text) and text[nxt + 1].isupper()):
            sentences.append(current.strip())
            current = ""
    if current.strip():
        sentences.append(current.strip())
    return sentences


def searchable(facts):
    parts = []
    for key in ["people", "topics", "discussion", "decisions", "followUp", "open"]:
        parts += facts.get(key, [])
    return "\n".join(parts).lower()


def rejection(sentence, facts):
    """Why the app would drop this sentence, or None when it keeps it. (The transcript-copy check needs a
    transcript and is not mirrored; fact sets have none.)"""
    s = sentence.strip()
    if len(s) < 12 or len(s) > 420:
        return "length"
    if s.endswith("?") or '"' in s or "“" in s:
        return "question or quote"
    if GENDERED.search(s):
        return "gendered pronoun"
    if META.search(s):
        return "talks about the minutes"
    if ABSENCE.search(s):
        return "comments on missing facts"
    if VAGUE.search(s) and not any(part.lower() in s.lower() for p in facts.get("people", []) for part in p.split()):
        return "vague filler"
    if not facts.get("decisions") and DECISION.search(s):
        return "claims a decision"
    source = searchable(facts)
    for raw in re.split(r"[^\w'\-]+", s):
        word = raw.strip("-'")
        if word.lower().endswith("'s"):
            word = word[:-2]
        if not word:
            continue
        lower = word.lower()
        if any(c.isdigit() for c in word):
            if lower not in source:
                return f"number not in facts: {word}"
        elif lower in CALENDAR and lower not in source:
            return f"date not in facts: {word}"
        elif word[0].isupper() and lower not in COMMON and lower not in source:
            return f"name not in facts: {word}"
    return None


def stem(word):
    for suffix in ["ing", "ed", "es", "s"]:
        if len(word) > len(suffix) + 3 and word.endswith(suffix):
            return word[:-len(suffix)]
    return word


def content_words(text, names):
    name_words = {part.lower() for name in names for part in name.split()}
    return {stem(w) for w in re.split(r"[^\w]+", text.lower()) if len(w) > 3 and w not in name_words}


def repeats(sentence, earlier, names):
    own = content_words(sentence, names)
    return len(own) >= 5 and len(own & content_words(earlier, names)) / len(own) >= 0.5


def verify(draft, facts):
    sentences = split_sentences(draft.strip())
    verdicts = []
    kept = []
    for sentence in sentences:
        why = rejection(sentence, facts)
        if why is None and any(repeats(sentence, k, facts.get("people", [])) for k in kept[1:]):
            why = "repeats an earlier sentence"
        if why is None and len(kept) >= 5:
            why = "beyond five sentences"
        if why is None:
            kept.append(sentence)
        verdicts.append((sentence, why))
    if not verdicts or verdicts[0][1] is not None:
        return None, verdicts
    text = " ".join(kept)
    return (text if len(text) >= 30 else None), verdicts


def run_model(llama_dir, model, prompt, tag):
    os.makedirs(WORK, exist_ok=True)
    prompt_file = os.path.join(WORK, f"summary_{tag}.txt")
    open(prompt_file, "w", encoding="utf-8", newline="").write(prompt)
    grammar = os.path.join(ENGINE, "Resources", "summary.gbnf")
    exe = os.path.join(llama_dir, "llama-completion.exe" if os.name == "nt" else "llama-completion")
    started = time.time()
    result = subprocess.run([exe, "-m", model, "-f", prompt_file, "--grammar-file", grammar, "-n", "220",
                             "--temp", "0", "--top-k", "1", "-c", "4096", "--no-display-prompt", "--simple-io",
                             "-no-cnv", "--no-escape"],
                            capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=900)
    output = result.stdout.replace("[end of text]", "").strip()
    try:
        return json.loads(output)["summary"], time.time() - started
    except (ValueError, KeyError):
        return None, time.time() - started


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--llama-dir", required=True)
    parser.add_argument("--model", required=True)
    parser.add_argument("--only", help="comma-separated case ids")
    parser.add_argument("--data", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "summary_facts.json"))
    args = parser.parse_args()
    cases = json.load(open(args.data, encoding="utf-8"))["cases"]
    only = set(args.only.split(",")) if args.only else None

    used = dropped = total_sentences = expected_hits = expected_total = forbidden_hits = 0
    scored = 0
    for case in cases:
        if only and case["id"] not in only:
            continue
        scored += 1
        facts = case["facts"]
        draft, seconds = run_model(args.llama_dir, args.model, prompt_for(facts), case["id"])
        print(f"== {case['id']} ({seconds:.0f}s)")
        if draft is None:
            print("   no parsable answer: the app keeps the template overview\n")
            continue
        final, verdicts = verify(draft, facts)
        for sentence, why in verdicts:
            total_sentences += 1
            mark = "keep" if why is None else f"DROP ({why})"
            dropped += why is not None
            print(f"   [{mark}] {sentence}")
        if final is None:
            print("   -> not used: the opening sentence failed; the app keeps the template overview")
        else:
            used += 1
            lower = final.lower()
            hits = [word for word in case.get("expect", []) if word.lower() in lower]
            bad = [word for word in case.get("forbid", []) if word.lower() in lower]
            expected_hits += len(hits)
            expected_total += len(case.get("expect", []))
            forbidden_hits += len(bad)
            print(f"   -> used. expected {len(hits)}/{len(case.get('expect', []))}"
                  + (f", FORBIDDEN: {', '.join(bad)}" if bad else ""))
        print()

    print("Summary")
    print(f"  cases: {scored}, paragraph used: {used}/{scored}")
    print(f"  sentences dropped by the checks: {dropped}/{total_sentences}")
    if expected_total:
        print(f"  expected words present: {expected_hits}/{expected_total}")
    print(f"  forbidden words in used paragraphs: {forbidden_hits}")


if __name__ == "__main__":
    main()
