#!/usr/bin/env python3
"""Build Protobowl's compact local question corpus.

The default input is the public protobowl-offline question pack (31 JavaScript
chunks). The output is newline-delimited JSON compressed with gzip, which the
self-hosted server can load without MongoDB or network access.
"""

import argparse
import gzip
import hashlib
import json
import os
import re
import sys
import urllib.request
from pathlib import Path

CHUNK_URL = "https://raw.githubusercontent.com/neotenic/protobowl-offline/master/qb-%d.js"
CHUNK_COUNT = 31

CATEGORY_ALIASES = {
    "literature": "Literature", "history": "History", "science": "Science",
    "fine arts": "Fine Arts", "mythology": "Mythology", "religion": "Religion",
    "philosophy": "Philosophy", "social science": "Social Science",
    "geography": "Geography", "current events": "Current Events",
    "trash": "Trash", "general": "General",
}

def norm_label(value):
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9 ]", "", str(value or "").lower().replace("-", " "))).strip()

def canonical_category(value):
    return CATEGORY_ALIASES.get(norm_label(value), str(value or "").strip() or "General")

def canonical_difficulty(value, *metadata):
    haystack = " ".join(str(x or "") for x in (value,) + metadata).lower()
    if re.search(r"\b(ms|middle school|junior high)\b", haystack):
        return "MS"
    if re.search(r"\b(hs|high school|highschool)\b", haystack):
        return "HS"
    if re.search(r"\b(open|masters?|professional)\b", haystack):
        return "Open"
    if re.search(r"\b(college|university|collegiate|academic)\b", haystack):
        return "College"
    return str(value or "").strip() or "College"

def packet_difficulty(question):
    haystack = " ".join(str(question.get(k) or "") for k in ("packet_difficulty", "round", "tournament", "difficulty")).lower()
    if re.search(r"\b(novice|easy|easiest|jv|junior varsity)\b", haystack):
        return "Novice"
    if re.search(r"\b(expert|open|masters?|nationals?|championship|elite)\b", haystack):
        return "Expert"
    if re.search(r"\b(hard|advanced|difficult|varsity|regionals?|sectionals?|winter)\b", haystack):
        return "Hard"
    if re.search(r"\b(regular|standard|normal|medium|invitational)\b", haystack):
        return "Regular"
    return {"MS": "Novice", "HS": "Regular", "College": "Regular", "Open": "Expert"}.get(question.get("difficulty"), "")

def clean_question(raw):
    q = dict(raw)
    q.pop("__v", None)
    q.pop("seen", None)
    if isinstance(q.get("_id"), dict):
        q["qid"] = q.pop("_id").get("$oid")
    q.setdefault("qid", hashlib.sha1((q.get("question", "") + "\0" + q.get("answer", "")).encode("utf-8")).hexdigest())
    q["type"] = q.get("type") or "qb"
    q["category"] = canonical_category(q.get("category"))
    q["difficulty"] = canonical_difficulty(q.get("difficulty"), q.get("tournament"), q.get("round"))
    q["packet_difficulty"] = packet_difficulty(q)
    try:
        q["year"] = int(q.get("year") or 0)
    except (TypeError, ValueError):
        q["year"] = 0
    q["question"] = re.sub(r"\s+", " ", str(q.get("question") or "")).strip()
    q["answer"] = re.sub(r"\s+", " ", str(q.get("answer") or "")).strip()
    if "inc_random" not in q:
        q["inc_random"] = float.fromhex("0." + hashlib.sha1(q["qid"].encode()).hexdigest()[:12])
    return q

def dedupe_key(q):
    return (
        re.sub(r"\s+", " ", q.get("question", "").lower()).strip(),
        re.sub(r"\s+", " ", q.get("answer", "").lower()).strip(),
    )

def iter_offline_chunk(text):
    start = text.index("= [") + 2
    end = text.rindex("]") + 1
    yield from json.loads(text[start:end])

def download_chunks(cache_dir):
    cache_dir = Path(cache_dir)
    cache_dir.mkdir(parents=True, exist_ok=True)
    for index in range(CHUNK_COUNT):
        target = cache_dir / ("qb-%d.js" % index)
        if not target.exists():
            print("downloading", target, file=sys.stderr)
            request = urllib.request.Request(CHUNK_URL % index, headers={"User-Agent": "protobowl-corpus-builder"})
            target.write_bytes(urllib.request.urlopen(request, timeout=60).read())
        yield target

def iter_source(source):
    path = Path(source) if source else None
    files = []
    if path and path.is_dir():
        files = sorted(path.glob("qb-*.js"), key=lambda p: int(re.search(r"qb-(\d+)", p.name).group(1)))
    elif path and path.is_file():
        files = [path]
    else:
        files = list(download_chunks(path or ".question-cache"))
    for filename in files:
        if filename.suffix == ".js":
            yield from iter_offline_chunk(filename.read_text(encoding="utf-8"))
        elif filename.suffix == ".gz":
            with gzip.open(filename, "rt", encoding="utf-8") as handle:
                for line in handle:
                    if line.strip():
                        yield json.loads(line)
        else:
            with open(filename, encoding="utf-8") as handle:
                for line in handle:
                    if line.strip():
                        yield json.loads(line)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", help="directory containing qb-*.js chunks or a JSONL/JSONL.gz corpus")
    parser.add_argument("--output", default="data/questions.jsonl.gz")
    parser.add_argument("--cache", default=".question-cache")
    args = parser.parse_args()

    seen = set()
    count = 0
    duplicates = 0
    invalid = 0
    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    source = args.source or args.cache
    with gzip.open(output, "wt", encoding="utf-8", compresslevel=9) as handle:
        for raw in iter_source(source):
            q = clean_question(raw)
            if not q["question"] or not q["answer"]:
                invalid += 1
                continue
            key = dedupe_key(q)
            if key in seen:
                duplicates += 1
                continue
            seen.add(key)
            handle.write(json.dumps(q, ensure_ascii=False, separators=(",", ":")) + "\n")
            count += 1
    print("wrote %d questions to %s (%d duplicates, %d invalid skipped)" % (count, output, duplicates, invalid))

if __name__ == "__main__":
    main()
