#!/usr/bin/env python3
"""Build Protobowl's compact static question corpus.

Input is a QBReader MongoDB JSON-lines backup. QBReader's database is itself
built from the public quizbowlpackets.com packet archive. The backup is large
and is not committed; this script emits small deterministic browser chunks.
"""

import argparse
import hashlib
import html
import json
import re
import shutil
from collections import defaultdict
from pathlib import Path

DIFFICULTY_LABELS = {
    0: "Pop Culture",
    1: "Middle School",
    2: "Easy High School",
    3: "Regular High School",
    4: "Hard High School",
    5: "National High School",
    6: "Easy College",
    7: "Medium College",
    8: "Regionals College",
    9: "Nationals College",
    10: "Open",
}

DIFFICULTY_GROUPS = {
    0: "Pop Culture",
    1: "MS",
    2: "HS",
    3: "HS",
    4: "HS",
    5: "HS",
    6: "College",
    7: "College",
    8: "College",
    9: "College",
    10: "Open",
}

FIELDS = [
    "id",
    "question",
    "answer",
    "category",
    "subcategory",
    "alternate_subcategory",
    "difficulty",
    "packet_difficulty",
    "difficulty_number",
    "tournament",
    "year",
    "round",
    "num",
    "type",
]

TAG_RE = re.compile(r"<[^>]+>")
UNDERLINE_RE = re.compile(r"<u>(.*?)</u>", re.I | re.S)
SPACE_RE = re.compile(r"\s+")


def mongo_int(value, default=0):
    if isinstance(value, dict):
        value = value.get("$numberInt", value.get("$numberLong", default))
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def clean_text(text):
    text = html.unescape(text or "")
    text = TAG_RE.sub("", text)
    return SPACE_RE.sub(" ", text).strip()


def convert_answer(answer):
    """Convert QBReader HTML answer markup to Protobowl {} required markup."""
    answer = html.unescape(answer or "")
    answer = UNDERLINE_RE.sub(lambda match: "{" + match.group(1) + "}", answer)
    answer = TAG_RE.sub("", answer)
    answer = answer.replace("\u201c", '"').replace("\u201d", '"')
    answer = answer.replace("\u2018", "'").replace("\u2019", "'")
    answer = SPACE_RE.sub(" ", answer).strip()
    if "{" not in answer:
        match = re.search(r"[\[(]", answer)
        if match:
            core, suffix = answer[:match.start()].strip(), answer[match.start():]
        else:
            core, suffix = answer, ""
        if core:
            answer = "{" + core + "}" + ((" " + suffix) if suffix else "")
    return answer


def stable_score(qid, salt=""):
    digest = hashlib.sha256((salt + qid).encode("ascii")).digest()
    return int.from_bytes(digest[:8], "big")


def parse_rows(path):
    seen = set()
    rows = []
    with path.open(encoding="utf-8") as source:
        for line in source:
            if not line.strip():
                continue
            raw = json.loads(line)
            question = clean_text(raw.get("question_sanitized") or raw.get("question"))
            answer = convert_answer(raw.get("answer"))
            if len(question) < 80 or len(answer) < 2:
                continue
            qid = raw.get("_id", {}).get("$oid")
            if not qid or qid in seen:
                continue
            seen.add(qid)
            difficulty_number = mongo_int(raw.get("difficulty"))
            packet_difficulty = DIFFICULTY_LABELS.get(difficulty_number, "Unspecified")
            difficulty = DIFFICULTY_GROUPS.get(difficulty_number, "Open")
            year = mongo_int(raw.get("set", {}).get("year"))
            packet = raw.get("packet", {})
            row = {
                "id": qid,
                "question": question,
                "answer": answer,
                "category": raw.get("category") or "Other Academic",
                "subcategory": raw.get("subcategory") or "",
                "alternate_subcategory": raw.get("alternate_subcategory") or "",
                "difficulty": difficulty,
                "packet_difficulty": packet_difficulty,
                "difficulty_number": difficulty_number,
                "tournament": raw.get("set", {}).get("name") or "Unknown tournament",
                "year": year,
                "round": str(packet.get("name") or ""),
                "num": mongo_int(raw.get("number")),
                "type": "qb",
            }
            rows.append(row)
    return rows


def choose_rows(rows, count):
    """Deterministically sample proportionally within each packet difficulty."""
    groups = defaultdict(list)
    for row in rows:
        groups[row["difficulty_number"]].append(row)

    # Sort each stratum deterministically. The hash is stable across input ordering,
    # while the tiny year term very mildly favors newer packets without excluding old ones.
    for difficulty, group in groups.items():
        group.sort(key=lambda row: (stable_score(row["id"], str(difficulty)) - row["year"] * 1000, row["id"]))

    total = len(rows)
    selected = []
    allocations = {}
    remainders = []
    assigned = 0
    for difficulty in sorted(groups):
        exact = count * len(groups[difficulty]) / total
        allocation = min(len(groups[difficulty]), int(exact))
        allocations[difficulty] = allocation
        assigned += allocation
        remainders.append((exact - allocation, difficulty))

    for _, difficulty in sorted(remainders, reverse=True):
        if assigned >= count:
            break
        if allocations[difficulty] < len(groups[difficulty]):
            allocations[difficulty] += 1
            assigned += 1

    # If rounding still leaves a deficit (normally at most a handful), round-robin
    # through strata until the requested corpus size is reached.
    while assigned < count:
        progressed = False
        for difficulty in sorted(groups):
            if allocations[difficulty] < len(groups[difficulty]):
                allocations[difficulty] += 1
                assigned += 1
                progressed = True
                if assigned >= count:
                    break
        if not progressed:
            break

    for difficulty, allocation in allocations.items():
        selected.extend(groups[difficulty][:allocation])

    # Final output order is random-looking but deterministic. Chunking therefore mixes
    # difficulties/categories/years and incremental imports are useful immediately.
    selected.sort(key=lambda row: (stable_score(row["id"], "output"), row["id"]))
    return selected[:count]


def write_chunks(rows, output_dir, chunk_size):
    if output_dir.exists():
        shutil.rmtree(output_dir)
    output_dir.mkdir(parents=True)

    chunks = []
    for index, start in enumerate(range(0, len(rows), chunk_size)):
        chunk_rows = rows[start:start + chunk_size]
        arrays = [[row[field] for field in FIELDS] for row in chunk_rows]
        payload = {
            "v": 1,
            "fields": FIELDS,
            "questions": arrays,
        }
        encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
        name = f"qb-{index}.js"
        (output_dir / name).write_text(
            "window.QUESTION_DB = window.QUESTION_DB || {};\n"
            f"window.QUESTION_DB[{index}] = {encoded};\n",
            encoding="utf-8",
        )
        chunks.append(name)

    categories = sorted({row["category"] for row in rows})
    subcategories = sorted({row["subcategory"] for row in rows if row["subcategory"]})
    difficulties = sorted({row["difficulty"] for row in rows})
    packet_difficulties = [DIFFICULTY_LABELS[key] for key in sorted(DIFFICULTY_LABELS)]
    years = [row["year"] for row in rows if row["year"]]
    manifest = {
        "version": 1,
        "source": "QBReader database backup derived from quizbowlpackets.com packets",
        "count": len(rows),
        "chunk_count": len(chunks),
        "chunk_size": chunk_size,
        "fields": FIELDS,
        "categories": categories,
        "subcategories": subcategories,
        "difficulties": difficulties,
        "packet_difficulties": packet_difficulties,
        "min_year": min(years) if years else 0,
        "max_year": max(years) if years else 0,
    }
    (output_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", nargs="?", default="data/source/tossups.json", type=Path)
    parser.add_argument("--output", default=Path("client/static/questions"), type=Path)
    parser.add_argument("--count", default=42000, type=int)
    parser.add_argument("--chunk-size", default=1000, type=int)
    args = parser.parse_args()

    rows = parse_rows(args.input)
    selected = choose_rows(rows, args.count)
    manifest = write_chunks(selected, args.output, args.chunk_size)
    size = sum(path.stat().st_size for path in args.output.glob("qb-*.js"))
    print(json.dumps({
        "input_rows": len(rows),
        "selected": len(selected),
        "chunks": manifest["chunk_count"],
        "min_year": manifest["min_year"],
        "max_year": manifest["max_year"],
        "uncompressed_bytes": size,
    }, indent=2))


if __name__ == "__main__":
    main()
