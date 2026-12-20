#!/usr/bin/env python3
"""Import quizbowl packet text into Protobowl's JSONL corpus format.

Supported inputs are UTF-8 text/Markdown/HTML and DOCX files. The importer
extracts numbered tossups terminated by ``ANSWER:`` lines, derives packet
metadata from filenames where possible, and classifies categories with a
small multinomial Naive Bayes model trained on the bundled question corpus.
It intentionally does not crawl remote websites; download packet files you
are licensed to use, then pass the files or directories to this tool.
"""

import argparse
import gzip
import hashlib
import html
import json
import math
import os
import re
import sys
import urllib.parse
import urllib.request
import zipfile
from collections import Counter, defaultdict
from pathlib import Path
from xml.etree import ElementTree

TOKEN_RE = re.compile(r"[a-z][a-z'-]{2,}")
NUMBER_START_RE = re.compile(r"^\s*(?:\(?(\d{1,2})\)?[.)]|\((\d{1,2})\))\s+(.+)$")
ANSWER_RE = re.compile(r"^\s*(?:ANSWER|Answer)\s*:\s*(.*)$")
YEAR_RE = re.compile(r"(?<!\d)(19\d\d|20\d\d)(?!\d)")

BONUS_MARKERS = re.compile(
    r"for\s+(?:ten|10)\s+points\s+(?:each|apiece)|answer\s+the\s+following\s+(?:three|parts)",
    re.I,
)


def open_text(filename, mode="rt"):
    if str(filename).endswith(".gz"):
        return gzip.open(filename, mode, encoding="utf-8")
    return open(filename, mode, encoding="utf-8")


def docx_text(filename):
    with zipfile.ZipFile(filename) as archive:
        xml = archive.read("word/document.xml")
    root = ElementTree.fromstring(xml)
    ns = {"w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"}
    paragraphs = []
    for paragraph in root.iter("{%s}p" % ns["w"]):
        pieces = []
        for node in paragraph.iter():
            if node.tag == "{%s}t" % ns["w"] and node.text:
                pieces.append(node.text)
            elif node.tag == "{%s}tab" % ns["w"]:
                pieces.append("\t")
        line = "".join(pieces).strip()
        if line:
            paragraphs.append(line)
    return "\n".join(paragraphs)


def html_text(text):
    text = re.sub(r"(?i)<\s*br\s*/?\s*>", "\n", text)
    text = re.sub(r"(?i)</\s*(p|div|li|tr|h\d)\s*>", "\n", text)
    text = re.sub(r"<[^>]+>", "", text)
    return html.unescape(text)


def read_packet(filename):
    suffix = filename.suffix.lower()
    if suffix == ".docx":
        return docx_text(filename)
    data = filename.read_text(encoding="utf-8", errors="replace")
    if suffix in (".html", ".htm"):
        data = html_text(data)
    return data


def download_packet(url, cache_dir):
    cache_dir = Path(cache_dir)
    cache_dir.mkdir(parents=True, exist_ok=True)
    parsed = urllib.parse.urlparse(url)
    name = os.path.basename(parsed.path) or "packet.txt"
    target = cache_dir / name
    if not target.exists():
        request = urllib.request.Request(url, headers={"User-Agent": "protobowl-packet-importer"})
        target.write_bytes(urllib.request.urlopen(request, timeout=90).read())
    return target


def iter_input_files(inputs, cache_dir):
    for value in inputs:
        if re.match(r"^https?://", value):
            try:
                yield download_packet(value, cache_dir)
            except Exception as exc:
                print("warning: could not download %s: %s" % (value, exc), file=sys.stderr)
            continue
        path = Path(value)
        if path.is_dir():
            for child in sorted(path.rglob("*")):
                if child.suffix.lower() in (".txt", ".md", ".html", ".htm", ".docx"):
                    yield child
        elif path.is_file():
            yield path
        else:
            print("warning: input not found: %s" % value, file=sys.stderr)


def clean_answer(answer):
    answer = html.unescape(answer or "")
    answer = re.sub(r"[“”„‟]", '"', answer)
    answer = re.sub(r"[‘’‚‛]", "'", answer)
    answer = re.sub(r"[‐‑‒–—―]", "-", answer)
    answer = re.sub(r"(?i)<\s*(?:u|strong|b)\s*>", "{", answer)
    answer = re.sub(r"(?i)<\s*/\s*(?:u|strong|b)\s*>", "}", answer)
    answer = re.sub(r"<[^>]+>", "", answer)
    answer = re.sub(r"\*\*([^*]+)\*\*", r"{\1}", answer)
    answer = re.sub(r"__([^_]+)__", r"{\1}", answer)
    answer = re.sub(r"\s+", " ", answer).strip()
    answer = re.sub(r"\s*\(\{?\d{1,2}\}?\)\s*$", "", answer).strip()
    if answer.count("{") != answer.count("}"):
        answer = answer.replace("{", "").replace("}", "")
    return answer


def clean_question_text(text):
    text = html.unescape(text or "")
    text = re.sub(r"<[^>]+>", "", text)
    text = re.sub(r"\s+", " ", text).strip()
    text = re.sub(r"\s+([,.;:!?])", r"\1", text)
    return text


def parse_tossups(text):
    """Return (number, question, answer) tuples using a line-oriented parser."""
    lines = [re.sub(r"\s+", " ", line).strip() for line in text.replace("\r", "\n").split("\n")]
    current = []
    number = None
    results = []

    def finish(answer):
        nonlocal current, number
        question = clean_question_text(" ".join(current))
        answer = clean_answer(answer)
        if question and answer and len(question) >= 40 and not BONUS_MARKERS.search(question):
            results.append((number, question, answer))
        current = []
        number = None

    pending_answer = False
    for raw_line in lines:
        line = raw_line.strip()
        if not line:
            continue
        answer_match = ANSWER_RE.match(line)
        if answer_match:
            if current:
                finish(answer_match.group(1))
            pending_answer = False
            continue
        if pending_answer:
            pending_answer = False
        start = NUMBER_START_RE.match(line)
        if start:
            current = []
            number = int(start.group(1) or start.group(2))
            remainder = start.group(3).strip()
            # Skip headings such as "1. Tossups" and bonus lead-ins later in finish().
            if remainder and not re.match(r"(?i)^(tossups?|bonuses?|packet|round)\b", remainder):
                current.append(remainder)
            continue
        if current:
            # Drop page headers/footers but preserve ordinary question text.
            if re.match(r"(?i)^page\s+\d+\s*(of\s+\d+)?$", line):
                continue
            current.append(line)
    return results


def tokens(text):
    return TOKEN_RE.findall(text.lower())


class CategoryClassifier:
    def __init__(self):
        self.counts = defaultdict(Counter)
        self.totals = Counter()
        self.vocabulary = set()

    def train(self, corpus_paths):
        trained = 0
        for corpus in corpus_paths:
            if not corpus.exists():
                continue
            try:
                with open_text(corpus) as handle:
                    for line in handle:
                        if not line.strip():
                            continue
                        try:
                            q = json.loads(line)
                        except ValueError:
                            continue
                        category = q.get("category") or "General"
                        words = tokens(q.get("question", ""))
                        if not words:
                            continue
                        counts = Counter(words)
                        self.counts[category].update(counts)
                        self.totals[category] += sum(counts.values())
                        self.vocabulary.update(counts)
                        trained += 1
            except (OSError, EOFError):
                continue
        return trained

    def classify(self, question):
        if not self.counts or not self.vocabulary:
            return "General"
        words = tokens(question)
        if not words:
            return "General"
        vocab_size = len(self.vocabulary)
        total_docs = sum(1 for _ in self.counts)
        best = ("General", -float("inf"))
        observed = Counter(words)
        for category, counts in self.counts.items():
            # Categories are roughly deliberately represented in quizbowl;
            # use a weak prior rather than allowing corpus size to dominate.
            score = math.log(1.0 / max(total_docs, 1))
            denominator = self.totals[category] + vocab_size
            for word, repetitions in observed.items():
                probability = (counts[word] + 1.0) / denominator
                score += repetitions * math.log(probability)
            if score > best[1]:
                best = (category, score)
        return best[0]


def infer_year(*values):
    for value in values:
        match = YEAR_RE.search(str(value or ""))
        if match:
            return int(match.group(1))
    return 0


def infer_difficulty(tournament, default="College"):
    value = (tournament or "").lower()
    if re.search(r"\b(ms|middle school|junior high)\b", value):
        return "MS"
    if re.search(r"\b(hs|high school|novice|junior varsity|jv)\b", value):
        return "HS"
    if re.search(r"\b(open|masters?|nationals?|championship)\b", value):
        return "Open"
    return default


def tournament_name(path):
    stem = path.stem
    stem = re.sub(r"(?i)\.(docx|txt|html?)$", "", stem)
    stem = re.sub(r"[_+]+", " ", stem)
    stem = re.sub(r"\s+", " ", stem).strip()
    return stem or path.parent.name or "Imported packet"


def corpus_paths(root):
    data = root / "data"
    if not data.exists():
        return []
    return sorted(data.glob("*.jsonl")) + sorted(data.glob("*.jsonl.gz"))


def key_for(question):
    return (
        re.sub(r"\s+", " ", question.get("question", "").lower()).strip(),
        re.sub(r"\s+", " ", question.get("answer", "").lower()).strip(),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inputs", nargs="+", help="packet files or directories")
    parser.add_argument("--output", default="data/imported_questions.jsonl.gz")
    parser.add_argument("--category", help="override automatic category classification")
    parser.add_argument("--difficulty", help="override inferred education level")
    parser.add_argument("--tournament", help="override tournament name")
    parser.add_argument("--year", type=int, help="override packet year")
    parser.add_argument("--no-classify", action="store_true", help="disable corpus-trained category classification")
    parser.add_argument("--root", default=os.getcwd(), help="repository root used to find training corpus")
    parser.add_argument("--packet-cache", default=".packet-cache", help="cache directory for packet URLs")
    args = parser.parse_args()

    root = Path(args.root)
    classifier = CategoryClassifier()
    trained = 0
    if not args.no_classify and not args.category:
        trained = classifier.train(corpus_paths(root))
        if trained:
            print("trained category classifier on %d local questions" % trained, file=sys.stderr)

    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    existing = []
    seen = set()
    if output.exists():
        with open_text(output) as handle:
            for line in handle:
                if not line.strip():
                    continue
                try:
                    q = json.loads(line)
                except ValueError:
                    continue
                existing.append(q)
                seen.add(key_for(q))

    added = 0
    duplicates = 0
    scanned = 0
    for filename in iter_input_files(args.inputs, args.packet_cache):
        try:
            text = read_packet(filename)
        except Exception as exc:
            print("warning: could not read %s: %s" % (filename, exc), file=sys.stderr)
            continue
        tournament = args.tournament or tournament_name(filename)
        year = args.year or infer_year(filename, tournament, text[:1000])
        difficulty = args.difficulty or infer_difficulty(tournament)
        parsed = parse_tossups(text)
        scanned += len(parsed)
        for number, question_text, answer in parsed:
            category = args.category or classifier.classify(question_text)
            digest = hashlib.sha1((question_text + "\0" + answer).encode("utf-8")).hexdigest()
            item = {
                "qid": digest,
                "type": "qb",
                "category": category,
                "difficulty": difficulty,
                "packet_difficulty": {"MS": "Novice", "HS": "Regular", "College": "Regular", "Open": "Expert"}.get(difficulty, ""),
                "tournament": tournament,
                "round": filename.stem,
                "num": number,
                "year": year,
                "question": question_text,
                "answer": answer,
                "inc_random": float.fromhex("0." + hashlib.sha1((digest + ":random").encode()).hexdigest()[:12]),
                "imported": True,
            }
            key = key_for(item)
            if key in seen:
                duplicates += 1
                continue
            seen.add(key)
            existing.append(item)
            added += 1

    if output.suffix == ".gz":
        temporary = output.with_name(output.name[:-3] + ".tmp.gz")
    else:
        temporary = output.with_name(output.name + ".tmp")
    with open_text(temporary, "wt") as handle:
        for item in existing:
            handle.write(json.dumps(item, ensure_ascii=False, separators=(",", ":")) + "\n")
    temporary.replace(output)
    print("imported %d new tossups into %s (%d parsed, %d duplicates)" % (added, output, scanned, duplicates))


if __name__ == "__main__":
    main()
