"""Score Manent's discussion pass on invented transcripts with the real on-device model, on a PC.

    python -X utf8 Scripts/task_eval/discussion_eval.py --llama-dir <llama.cpp b12491 folder> --model <model.gguf>

Needs llama.cpp release b12491 and the app's model file (see summary_eval.py). The prompt is read from
LocalLanguageModel.writeDiscussion and the grammar from Resources/discussion.gbnf, so the score reflects what ships.
Every point is checked with a mirror of MinutesDiscussionWriter.isSupported (keep the two in step) and printed with
keep or drop and the reason. discussion_cases.json holds invented meetings only. Never add recorded meeting text here.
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
WORK = os.path.join(ROOT, "build", "discussion_eval")


def system_prompt():
    source = open(os.path.join(ENGINE, "Model", "LocalLanguageModel.swift"), encoding="utf-8").read()
    body = source[source.index("func writeDiscussion"):]
    literal = body[body.index('"""') + 3:]
    literal = literal[:literal.index("<|im_end|>")]
    text = "\n".join(line[8:] for line in literal.split("\n"))
    return text.split("<|im_start|>system\n", 1)[1]


# ---- Mirror of MinutesDiscussionWriter.isSupported (Swift). Keep in step. ----
GENDERED = re.compile(r"(?i)\b(?:he|she|him|his|her|hers|himself|herself)\b")
PERSON = re.compile(r"(?i)\b(?:we|we're|we'll|our|us|you|your|i|i'm|i'll|me|my)\b")
OWN_SECTION = re.compile(r"(?i)\b(?:decid\w*|decision\w*|agree\w*|resolv\w*|approv\w*|finali[sz]\w*|chose|chosen|"
                         r"select\w*|instruct\w*|assign\w*|tasked|task|responsib\w*|request\w*|asked \w+ to|advis\w*|should|must|needs? to|needed to|told|urg\w*|next meeting)\b")
FRAMING = set("""reported report reports mentioned mention noted note discussed discuss suggested suggest said talked
raised explained described considered consider provided details detail shared stated outlined highlighted pointed
observed added asked about that this these those there their with from into which were was been being have has had
also meeting team option options possible possibility potential current currently regarding concerning approach
including such more most less than between whether other another using used""".split())
CALENDAR = {"monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february",
            "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
            "today", "tomorrow", "yesterday", "tonight", "week", "month", "year"}
COMMON = {"the", "a", "an", "it", "they", "this", "there", "both", "all"}


def stem(word):
    for suffix in ["ing", "ed", "es", "s", "ly"]:
        if len(word) > len(suffix) + 3 and word.endswith(suffix):
            return word[:-len(suffix)]
    return word


def words(text):
    result = []
    for piece in re.split(r"[^\w'.]+", text):
        word = piece.strip("'.")
        if word.lower().endswith("'s"):
            word = word[:-2]
        if word:
            result.append(word)
    return result


def rejection(text, sources, speakers, people):
    t = text.strip()
    if not (15 <= len(t) <= 260) or not t.endswith(".") or "?" in t or '"' in t or "[" in t:
        return "format"
    if re.search(r"\bL\d+\b", t):
        return "line label"
    if GENDERED.search(t):
        return "gendered pronoun"
    if PERSON.search(t):
        return "first or second person"
    if OWN_SECTION.search(t):
        return "decision, task or next meeting"
    source = "\n".join(sources).lower()
    if any(" ".join(words(s.lower())) == " ".join(words(t.lower())) for s in sources):
        return "copies a line"
    speaker_words = {w for s in speakers for w in words(s.lower())}
    person_words = {w for p in people for w in words(p.lower())}
    source_stems = {stem(w) for w in words(source)}
    content = grounded = 0
    for index, word in enumerate(words(t)):
        lower = word.lower()
        if any(c.isdigit() for c in word):
            if lower not in source:
                return f"number not in lines: {word}"
            continue
        if lower in CALENDAR and lower not in source:
            return f"date not in lines: {word}"
        if lower in person_words:
            if lower not in speaker_words and lower not in source:
                return f"names someone who is not in the cited lines: {word}"
            continue
        if word[0].isupper() and index > 0 and lower not in COMMON and lower not in source:
            return f"name not in lines: {word}"
        if len(lower) <= 3 or lower in FRAMING:
            continue
        content += 1
        grounded += stem(lower) in source_stems
    if content < 2 or grounded / content < 0.5:
        return f"not grounded ({grounded}/{content} words from the cited lines)"
    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--llama-dir", required=True)
    parser.add_argument("--model", required=True)
    parser.add_argument("--only")
    parser.add_argument("--data", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "discussion_cases.json"))
    args = parser.parse_args()
    os.makedirs(WORK, exist_ok=True)
    cases = json.load(open(args.data, encoding="utf-8"))["cases"]
    only = set(args.only.split(",")) if args.only else None
    system = system_prompt()
    grammar = os.path.join(ENGINE, "Resources", "discussion.gbnf")
    exe = os.path.join(args.llama_dir, "llama-completion.exe" if os.name == "nt" else "llama-completion")
    total = kept_total = hits = expected = forbidden = 0
    for case in cases:
        if only and case["id"] not in only:
            continue
        lines = case["lines"]
        user = "\n".join(f"L{i + 1} [{speaker}] {text}" for i, (speaker, text) in enumerate(lines))
        prompt = (f"<|im_start|>system\n{system}<|im_end|>\n<|im_start|>user\n{user.replace('<|', '<​|')}"
                  "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")
        prompt_file = os.path.join(WORK, f"discussion_{case['id']}.txt")
        open(prompt_file, "w", encoding="utf-8", newline="").write(prompt)
        started = time.time()
        result = subprocess.run([exe, "-m", args.model, "-f", prompt_file, "--grammar-file", grammar, "-n", "420",
                                 "--temp", "0", "--top-k", "1", "-c", "2048", "--no-display-prompt", "--simple-io",
                                 "-no-cnv", "--no-escape"],
                                capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=900)
        print(f"== {case['id']} ({time.time() - started:.0f}s)")
        try:
            points = json.loads(result.stdout.replace("[end of text]", "").strip())["points"]
        except (ValueError, KeyError):
            print("   no parsable answer\n")
            continue
        people = sorted({speaker for speaker, _ in lines})
        kept = []
        for point in points:
            numbers = [int(x[1:]) for x in point["lines"] if x[1:].isdigit() and 0 < int(x[1:]) <= len(lines)]
            sources = [lines[n - 1][1] for n in numbers]
            speakers = [lines[n - 1][0] for n in numbers]
            why = rejection(point["text"], sources, speakers, people) if numbers else "cites no line"
            total += 1
            if why is None:
                kept.append(point["text"])
            print(f"   [{'keep' if why is None else 'DROP (' + why + ')'}] {point['text']} {point['lines']}")
        text = " ".join(kept).lower()
        found = [w for w in case.get("expect", []) if w.lower() in text]
        bad = [w for w in case.get("forbid", []) if w.lower() in text]
        kept_total += len(kept)
        hits += len(found)
        expected += len(case.get("expect", []))
        forbidden += len(bad)
        print(f"   -> kept {len(kept)}/{len(points)}, expected {len(found)}/{len(case.get('expect', []))}"
              + (f", FORBIDDEN: {', '.join(bad)}" if bad else "") + "\n")
    print("Summary")
    print(f"  points kept: {kept_total}/{total}")
    print(f"  expected words present: {hits}/{expected}")
    print(f"  forbidden words in kept points: {forbidden}")


if __name__ == "__main__":
    main()
