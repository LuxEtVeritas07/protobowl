#!/usr/bin/env python3
"""Import quizbowl questions into Protobowl's normalized JSONL format.

Sources supported:
  * legacy neotenic/protobowl-offline qb-*.js shards
  * quizbowlpackets.com set pages (PDF and DOCX packets)
  * local text/PDF/DOCX packets

The importer intentionally uses only public packet metadata and produces a local
question database for a self-hosted instance.
"""

import argparse
import gzip
import hashlib
import html
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urljoin, urlparse

USER_AGENT = 'protobowl-importer/1.0'


def fetch(url, binary=False):
    req = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    with urllib.request.urlopen(req, timeout=45) as response:
        data = response.read()
    return data if binary else data.decode('utf-8', 'replace')


def clean(text):
    text = html.unescape(str(text or ''))
    replacements = {
        '\u201c': '"', '\u201d': '"', '\u2018': "'", '\u2019': "'",
        '\u2013': '-', '\u2014': '-', '\u2212': '-', '\ufb01': 'fi', '\ufb02': 'fl',
        '\x0c': ' ', '\u00ad': '', '\u200b': '', '\u200c': '', '\u200d': '', '\ufeff': '',
    }
    for old, new in replacements.items():
        text = text.replace(old, new)
    return re.sub(r'\s+', ' ', text).strip()


def sha1(text):
    return hashlib.sha1(text.encode('utf-8')).hexdigest()


def strip_page_furniture(text, tournament=''):
    lines = []
    for line in text.splitlines():
        line = line.strip('\x0c ')
        if not line:
            lines.append('')
            continue
        if re.match(r'^Page \d+ of \d+$', line, re.I):
            continue
        if re.match(r'^.+\bRound\s+\d+\s*$', line) and len(line) < 100:
            continue
        if re.match(r'^.+·\s*Round\s+\d+', line) and len(line) < 120:
            continue
        if tournament and clean(tournament).lower() in clean(line).lower() and 'round' in line.lower() and len(line) < 120:
            continue
        lines.append(line)
    return '\n'.join(lines)


def pdf_to_text(path):
    try:
        result = subprocess.run(
            ['pdftotext', '-raw', str(path), '-'],
            check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=45
        )
        return result.stdout.decode('utf-8', 'replace')
    except (OSError, subprocess.SubprocessError) as exc:
        raise RuntimeError('pdftotext is required for PDF import') from exc


def docx_to_text(path):
    """Extract DOCX paragraphs, marking underlined runs with <u> tags."""
    ns = {'w': 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'}
    paragraphs = []
    with zipfile.ZipFile(path) as archive:
        xml_data = archive.read('word/document.xml')
    root = ET.fromstring(xml_data)
    for para in root.iter('{%s}p' % ns['w']):
        pieces = []
        for run in para.iter('{%s}r' % ns['w']):
            props = run.find('w:rPr', ns)
            underlined = props is not None and props.find('w:u', ns) is not None
            text = ''.join(node.text or '' for node in run.iter('{%s}t' % ns['w']))
            if not text:
                continue
            pieces.append('<u>%s</u>' % text if underlined else text)
        line = ''.join(pieces).strip()
        if line:
            paragraphs.append(line)
    return '\n'.join(paragraphs)


def text_from_packet(path):
    suffix = Path(path).suffix.lower()
    if suffix == '.pdf':
        return pdf_to_text(path)
    if suffix == '.docx':
        return docx_to_text(path)
    return Path(path).read_text(encoding='utf-8', errors='replace')


def normalize_answer(answer):
    answer = clean(answer)
    answer = re.sub(r'^ANSWER\s*:\s*', '', answer, flags=re.I)
    # Legacy shards occasionally concatenated the following bonus after writer
    # or category initials. Angle-bracketed text is never meaningful in a
    # quizbowl answerline, so treat it as metadata and discard the tail.
    answer = re.sub(r'\s+(?:Bonus|BONUS)\b.*$', '', answer)
    answer = re.sub(r'\s*\[10\]\s*.*$', '', answer)
    # Preserve semantic underlining in DOCX answer lines as Protobowl bolding.
    answer = re.sub(r'<u>(.*?)</u>', r'{\1}', answer, flags=re.I | re.S)
    answer = re.sub(r'\}\s*\{', '', answer)
    # Raw PDF extraction often isolates an unbolded plural suffix as its own
    # text run ("chromosome s"). Rejoin that suffix for readable answerlines.
    answer = re.sub(r'\b([A-Za-z]{3,}) s\b', r'\1s', answer)
    answer = re.sub(r'</?u>', '', answer, flags=re.I)
    answer = re.sub(r'\s*<[^<>]{1,100}>.*$', '', answer)
    answer = re.sub(r'\s+([,;:)\]])', r'\1', answer)
    answer = re.sub(r'([(\[])\s+', r'\1', answer)
    # Tournament answerlines often append explanatory parenthetical notes
    # after the bracketed accept/prompt directives. Those notes are useful
    # for editors, but noisy in gameplay and not part of the answer.
    answer = re.sub(r'\s+\((?:[^()\s]+\s+){4}[^()]*\)\s*$', '', answer)
    if ']' in answer:
        answer = re.sub(r'\s+\([^()]*\)\s*$', '', answer)
    answer = clean(answer)
    if answer.count('{') != answer.count('}'):
        answer = answer.replace('{', '').replace('}', '')
    return answer


CATEGORY_RULES = [
    ('Trash', {
        'song': 4, 'album': 4, 'music video': 4, 'singer': 3, 'band': 3, 'film': 4,
        'movie': 4, 'television': 4, 'tv': 3, 'sitcom': 4, 'video game': 5, 'sport': 3,
        'football': 3, 'baseball': 3, 'basketball': 3, 'soccer': 3, 'olympics': 2,
        'actor': 3, 'actress': 3, 'director': 2, 'marvel': 3, 'anime': 4, 'youtube': 3,
    }),
    ('Fine Arts', {
        'painting': 5, 'painter': 4, 'sculpture': 4, 'sculptor': 4, 'opera': 5,
        'composer': 5, 'symphony': 5, 'concerto': 5, 'sonata': 4, 'ballet': 4,
        'orchestra': 3, 'instrument': 3, 'jazz': 4, 'museum': 2, 'portrait': 3,
        'fresco': 4, 'architecture': 3, 'cathedral': 2, 'photograph': 3, 'aria': 4,
    }),
    ('Science', {
        'atom': 4, 'molecule': 4, 'chemical': 4, 'element': 3, 'compound': 4,
        'organism': 4, 'species': 3, 'cell': 4, 'protein': 4, 'enzyme': 4, 'virus': 4,
        'bacteria': 4, 'physics': 4, 'quantum': 5, 'particle': 4, 'force': 3,
        'energy': 3, 'equation': 3, 'theorem': 4, 'mathematical': 4, 'number': 3,
        'astronomy': 4, 'planet': 3, 'star': 2, 'telescope': 3, 'scientist': 3,
        'experiment': 2, 'dna': 4, 'rna': 4, 'evolution': 3, 'geological': 3,
    }),
    ('Literature', {
        'novel': 5, 'poem': 5, 'poet': 5, 'author': 4, 'writer': 3, 'literature': 4,
        'protagonist': 4, 'character': 2, 'play': 3, 'playwright': 4, 'sonnet': 5,
        'epic': 3, 'short story': 5, 'essays': 3, 'memoir': 4, 'narrator': 3,
        'literary': 4, 'shakespeare': 4, 'dickens': 4, 'hemingway': 4,
    }),
    ('History', {
        'war': 4, 'battle': 5, 'president': 4, 'king': 3, 'queen': 3, 'emperor': 4,
        'empire': 4, 'dynasty': 4, 'revolution': 4, 'treaty': 4, 'congress': 3,
        'parliament': 3, 'prime minister': 4, 'assassinated': 4, 'independence': 3,
        'century': 2, 'ancient': 3, 'medieval': 3, 'colony': 3, 'election': 3,
        'speech': 2, 'general': 2, 'admiral': 3, 'reform': 2,
    }),
    ('Religion', {
        'religion': 5, 'god': 4, 'goddess': 4, 'deity': 5, 'bible': 5, 'biblical': 5,
        'quran': 5, 'islam': 5, 'christian': 4, 'christianity': 5, 'jewish': 4,
        'judaism': 5, 'hindu': 5, 'buddhist': 5, 'buddhism': 5, 'prophet': 4,
        'church': 3, 'mythology': 4, 'myth': 3, 'saint': 3, 'pope': 3, 'sacred': 3,
    }),
    ('Mythology', {
        'zeus': 5, 'hera': 5, 'athena': 5, 'apollo': 5, 'hades': 5, 'poseidon': 5,
        'odysseus': 5, 'achilles': 5, 'norse': 4, 'odin': 5, 'thor': 5, 'loki': 5,
        'greek god': 5, 'roman god': 5, 'underworld': 3, 'hero': 2, 'mythological': 5,
    }),
    ('Philosophy', {
        'philosopher': 5, 'philosophy': 5, 'ethics': 4, 'metaphysics': 5, 'logic': 4,
        'epistemology': 5, 'ontology': 5, 'utilitarian': 5, 'kant': 5, 'plato': 4,
        'aristotle': 4, 'nietzsche': 4, 'existential': 5, 'thought experiment': 4,
    }),
    ('Social Science', {
        'economics': 5, 'economist': 5, 'market': 3, 'inflation': 4, 'psychology': 5,
        'psychologist': 5, 'sociology': 5, 'anthropology': 5, 'political science': 5,
        'linguistics': 5, 'game theory': 5, 'supply and demand': 5, 'capitalism': 4,
    }),
    ('Geography', {
        'country': 5, 'capital': 4, 'river': 4, 'mountain': 4, 'island': 4,
        'ocean': 4, 'sea': 3, 'lake': 4, 'desert': 4, 'border': 3, 'city': 3,
        'continent': 4, 'strait': 4, 'canal': 4, 'peninsula': 4, 'province': 3,
    }),
]

SCIENCE_SUBCATS = [
    ('Biology', ['organism', 'species', 'cell', 'protein', 'enzyme', 'virus', 'bacteria', 'dna', 'rna', 'evolution', 'plant', 'animal', 'photosynthesis']),
    ('Chemistry', ['molecule', 'chemical', 'element', 'compound', 'acid', 'base', 'reaction', 'electron configuration', 'periodic table']),
    ('Physics', ['quantum', 'particle', 'force', 'energy', 'momentum', 'relativity', 'photon', 'electron', 'gravity', 'thermodynamics']),
    ('Mathematics', ['theorem', 'mathematical', 'equation', 'number', 'prime', 'integral', 'derivative', 'matrix', 'probability', 'geometry']),
    ('Earth and Space Science', ['planet', 'star', 'telescope', 'astronomy', 'geological', 'volcano', 'earthquake', 'mineral', 'moon']),
    ('Computer Science', ['algorithm', 'computer', 'programming', 'data structure', 'binary', 'encryption']),
]


def keyword_score(text, keywords):
    score = 0
    lowered = text.lower()
    for needle, weight in keywords.items():
        if re.search(r'\b' + re.escape(needle) + r'\b', lowered):
            score += weight
    return score


def classify(question, answer):
    text = (question[:1200] + ' ' + answer).lower()
    scores = []
    for category, rules in CATEGORY_RULES:
        scores.append((keyword_score(text, rules), category))
    scores.sort(reverse=True)
    category = scores[0][1] if scores and scores[0][0] > 0 else 'Other'
    if category == 'Religion' and keyword_score(text, {k: v for k, v in CATEGORY_RULES[5][1].items()}):
        category = 'Mythology'
    subcategory = category
    if category == 'Science':
        best = ('Other Science', 0)
        for sub, words in SCIENCE_SUBCATS:
            score = sum(2 for word in words if re.search(r'\b' + re.escape(word) + r'\b', text))
            if score > best[1]:
                best = (sub, score)
        subcategory = best[0]
    elif category == 'Literature':
        if re.search(r'\b(poem|poet|poetry|sonnet)\b', text):
            subcategory = 'Poetry'
        elif re.search(r'\b(play|playwright|drama|shakespeare)\b', text):
            subcategory = 'Drama'
        elif re.search(r'\bamerican\b', text):
            subcategory = 'American Literature'
        elif re.search(r'\b(british|english)\b', text):
            subcategory = 'British Literature'
        else:
            subcategory = 'World Literature'
    elif category == 'Fine Arts':
        subcategory = 'Music' if re.search(r'\b(opera|composer|symphony|concerto|instrument|jazz|song|orchestra)\b', text) else 'Visual Arts'
    elif category == 'History':
        if re.search(r'\b(president|congress|american|united states|civil war)\b', text):
            subcategory = 'American History'
        elif re.search(r'\b(ancient|roman empire|greece|egypt)\b', text):
            subcategory = 'Ancient History'
        elif re.search(r'\b(europe|britain|france|england|germany|russia)\b', text):
            subcategory = 'European History'
        else:
            subcategory = 'World History'
    elif category == 'Trash':
        subcategory = 'Sports' if re.search(r'\b(football|baseball|basketball|soccer|sport|olympics)\b', text) else 'Popular Culture'
    return category, subcategory


def category_from_label(label):
    label = clean(label)
    lower = label.lower()
    if not label:
        return '', ''
    if 'literature' in lower:
        parent = 'Literature'
    elif re.search(r'history|government|politics', lower):
        parent = 'History'
    elif re.search(r'paint|sculpt|music|art|opera|architecture|film|photograph|jazz|ballet', lower):
        parent = 'Fine Arts'
    elif re.search(r'biology|chemistry|physics|math|computer|astronomy|earth|science', lower):
        parent = 'Science'
    elif re.search(r'religion|theology|bible', lower):
        parent = 'Religion'
    elif re.search(r'myth', lower):
        parent = 'Mythology'
    elif re.search(r'philosoph', lower):
        parent = 'Philosophy'
    elif re.search(r'econom|psych|sociolog|anthropolog|linguistic|political science', lower):
        parent = 'Social Science'
    elif re.search(r'geograph', lower):
        parent = 'Geography'
    elif re.search(r'current events', lower):
        parent = 'Current Events'
    elif re.search(r'trash|pop culture|sports', lower):
        parent = 'Trash'
    else:
        parent = ''
    return parent, label


def extract_tossups(text):
    # PDF extraction may preserve bidirectional isolate controls and zero-width
    # spaces around every glyph run. They are invisible to readers but break
    # answerline and question-number parsing.
    text = re.sub(r'[\u200b-\u200d\u202a-\u202e\u2066-\u2069\ufeff]', '', text)
    text = strip_page_furniture(text)
    start = re.search(r'\bTOSSUPS\b', text, re.I)
    if start:
        text = text[start.end():]
    end = re.search(r'\bBONUSES\b', text, re.I)
    if end:
        text = text[:end.start()]

    marker = re.compile(r'^\s*\(?(\d{1,2})\)?\s*[.)]\s+', re.M)
    matches = list(marker.finditer(text))
    tossups = []
    for index, match in enumerate(matches):
        number = int(match.group(1))
        stop = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        block = text[match.start():stop]
        ans = re.search(r'\bANSWER\s*:\s*', block, re.I)
        if not ans:
            continue
        raw_question = block[:ans.start()]
        raw_answer = block[ans.end():]
        raw_question = re.sub(r'^\s*\(?\d{1,2}\)?\s*[.)]\s+', '', raw_question).strip()
        # Remove trailing blank-separated page headers, but keep wrapped directives.
        raw_answer = re.sub(r'\n\s*(?:Page \d+ of \d+|[^\n]{0,70}Round \d+)\s*$', '', raw_answer).strip()
        category = ''
        subcategory = ''
        # Recent packet DOCX files often carry structured writer/category metadata
        # after the answer: <Writer, Science - Biology> ~12345~ <Editor: Name>.
        tail = re.search(r'<[^,<>]+,\s*([^<>]+)>\s*~\d+~', raw_answer, re.I)
        if tail:
            parts = [clean(part) for part in re.split(r'[-\u2013\u2014]', tail.group(1)) if clean(part)]
            if parts:
                category = parts[0]
                subcategory = ' - '.join(parts[1:]) if len(parts) > 1 else parts[0]
            raw_answer = raw_answer[:tail.start()].strip()
        simple_tail = re.search(r'<((?!/?(?:u|b|strong|em|i)\b)[^<>~]+)>\s*$', raw_answer)
        if simple_tail:
            parent, label = category_from_label(simple_tail.group(1))
            if parent and not category:
                category = parent
                subcategory = label
            raw_answer = raw_answer[:simple_tail.start()].strip()
        question = clean(raw_question)
        answer = normalize_answer(raw_answer)
        if len(question) > 80 and answer:
            tossups.append({'num': number, 'question': question, 'answer': answer, 'category': category, 'subcategory': subcategory})

    if len(tossups) >= 5:
        return tossups

    # Some modern DOCX packets omit visible question numbers entirely: each
    # tossup paragraph is followed by an ANSWER paragraph and a writer/category
    # paragraph. Parse that structure as a fallback instead of dropping the set.
    unnumbered = []
    answer_matches = list(re.finditer(r'\bANSWER\s*:\s*', text, re.I))
    cursor = 0
    for index, ans in enumerate(answer_matches):
        raw_question = text[cursor:ans.start()].strip()
        line_end = text.find('\n', ans.end())
        if line_end < 0:
            line_end = len(text)
        raw_answer = text[ans.end():line_end].strip()
        category = ''
        subcategory = ''

        inline_tail = re.search(r'<((?!/?(?:u|b|strong|em|i)\b)[^<>~]+)>\s*$', raw_answer)
        if inline_tail:
            label = inline_tail.group(1)
            subject = re.split(r'\s+[-\u2013\u2014]\s+', label)[-1] if re.search(r'\s+[-\u2013\u2014]\s+', label) else label
            category, subcategory = category_from_label(subject)
            subcategory = clean(subject) if category else subcategory
            raw_answer = raw_answer[:inline_tail.start()].strip()

        cursor = line_end + 1
        lines = text[cursor:].splitlines(True)
        skipped = 0
        for line in lines:
            stripped = line.strip()
            if re.match(r'^<[^<>]+>$', stripped):
                label = stripped[1:-1]
                subject = re.split(r'\s+[-\u2013\u2014]\s+', label)[-1] if re.search(r'\s+[-\u2013\u2014]\s+', label) else label
                parent, detail = category_from_label(subject)
                if parent and not category:
                    category = parent
                    subcategory = clean(subject)
                skipped += len(line)
            elif not stripped:
                skipped += len(line)
            else:
                break
        cursor += skipped

        question = clean(raw_question)
        answer = normalize_answer(raw_answer)
        if len(question) > 80 and answer:
            unnumbered.append({'num': index + 1, 'question': question, 'answer': answer, 'category': category, 'subcategory': subcategory})

    return unnumbered if len(unnumbered) > len(tossups) else tossups


def parse_legacy_shard(url):
    text = fetch(url)
    start = text.find('= [')
    if start < 0:
        return []
    rows = json.loads(text[start + 2:].strip().rstrip(';'))
    output = []
    for row in rows:
        row = dict(row)
        if isinstance(row.get('_id'), dict):
            row['qid'] = row['_id'].get('$oid')
        row['source'] = 'protobowl-offline'
        output.append(row)
    return output


ARCHIVE_INDEX_CACHE = {}
LEVEL_NAMES = {1: 'MS', 2: 'HS', 3: 'College', 4: 'Open'}
PACKET_DIFFICULTY_NAMES = {1: 'Novice', 2: 'Regular', 3: 'Hard', 4: 'Nationals'}


def archive_index(domain):
    root = domain.rstrip('/')
    if root not in ARCHIVE_INDEX_CACHE:
        try:
            ARCHIVE_INDEX_CACHE[root] = fetch(root + '/')
        except Exception:
            ARCHIVE_INDEX_CACHE[root] = ''
    return ARCHIVE_INDEX_CACHE[root]


def archive_metadata(set_id, domain='https://quizbowlpackets.com'):
    """Read level/difficulty metadata embedded in the archive index.

    Set pages expose human-readable labels, but the archive uses one shared
    difficulty scale across high school, college, and open sets. The numeric
    index metadata lets us distinguish regular college sets from open events
    without relying on tournament-name heuristics.
    """
    roots = [domain.rstrip('/')]
    for root in ('https://quizbowlpackets.com', 'https://collegiate.quizbowlpackets.com', 'https://ms.quizbowlpackets.com', 'https://popculture.quizbowlpackets.com'):
        if root not in roots:
            roots.append(root)
    needle = '\\"set_id\\":%s,' % set_id
    for root in roots:
        page = archive_index(root)
        pos = page.find(needle)
        if pos < 0:
            continue
        fragment = page[pos:pos + 1200]
        level_match = re.search(r'\\"level\\":(\d+)', fragment)
        difficulty_match = re.search(r'\\"difficulty\\":(\d+|null)', fragment)
        level = int(level_match.group(1)) if level_match else 0
        difficulty = int(difficulty_match.group(1)) if difficulty_match and difficulty_match.group(1) != 'null' else 0
        if level:
            return {'level': level, 'difficulty_number': difficulty}
    return {'level': 0, 'difficulty_number': 0}


ARCHIVE_DOMAINS = {
    'hs': 'https://quizbowlpackets.com',
    'college': 'https://collegiate.quizbowlpackets.com',
    'ms': 'https://ms.quizbowlpackets.com',
    'popculture': 'https://popculture.quizbowlpackets.com',
}


def decode_archive_string(value):
    try:
        return json.loads('"' + value + '"')
    except Exception:
        return value.replace('\\"', '"').replace('\\u0026', '&')


def archive_entries(kinds=None):
    """Return public archive metadata, newest first, for selected archive kinds."""
    kinds = kinds or list(ARCHIVE_DOMAINS)
    entries = []
    for kind in kinds:
        domain = ARCHIVE_DOMAINS[kind]
        page = archive_index(domain)
        positions = list(re.finditer(r'\\"set_id\\":(\d+),', page))
        for index, match in enumerate(positions):
            end_pos = positions[index + 1].start() if index + 1 < len(positions) else match.start() + 1800
            fragment = page[match.start():end_pos]

            def string_field(key):
                found = re.search(r'\\"' + key + r'\\":\\"((?:\\\\.|[^\\"])*)\\"', fragment)
                return decode_archive_string(found.group(1)) if found else ''

            def number_field(key):
                found = re.search(r'\\"' + key + r'\\":(\d+|null)', fragment)
                return int(found.group(1)) if found and found.group(1) != 'null' else None

            entries.append({
                'id': number_field('set_id'),
                'name': string_field('set_name'),
                'level': number_field('level'),
                'difficulty': number_field('difficulty'),
                'set_type': number_field('set_type'),
                'subjects': string_field('subjects'),
                'kind': kind,
                'domain': domain,
            })
    return entries


LOW_QUALITY_SET_PATTERN = re.compile(
    r'\b(?:side[- ]event|shootout|scrimmage|practice packet|single packet|bonusless|speedcheck)\b',
    re.I,
)


def high_quality_academic_entry(entry):
    """Mainline academic all-subject tournaments, excluding side/pop-culture material.

    The archive does not expose an editorial quality score. This operational filter
    therefore keeps standard academic tournament records and removes the formats most
    likely to be vanity, single-packet, pop-culture, or side-event material.
    """
    if not entry.get('id') or entry.get('kind') == 'popculture':
        return False
    if entry.get('set_type') in (2, 3, 4):
        return False
    subjects = clean(entry.get('subjects', '')).lower()
    if subjects and subjects != 'all-subject':
        return False
    name = clean(entry.get('name', ''))
    if not name or LOW_QUALITY_SET_PATTERN.search(name):
        return False
    return True


def archive_set_ids(kinds=None, quality='all'):
    """Return public archive set IDs, newest first, for selected archive kinds."""
    entries = archive_entries(kinds)
    if quality == 'academic':
        entries = [entry for entry in entries if high_quality_academic_entry(entry)]
    return [entry['id'] for entry in entries if entry.get('id')]


def parse_set_page(set_id, domain='https://quizbowlpackets.com'):
    url = '%s/%s/' % (domain.rstrip('/'), set_id)
    page = fetch(url)
    title_match = re.search(r'<h1[^>]*>(.*?)</h1>', page, re.S | re.I)
    title = clean(re.sub('<[^>]+>', ' ', title_match.group(1))) if title_match else 'Packet set %s' % set_id
    plain = clean(re.sub('<[^>]+>', ' ', html.unescape(page)))
    difficulty = ''
    diff_match = re.search(r'Difficulty:\s*([^●]+?)\s*●', plain, re.I)
    if diff_match:
        difficulty = clean(diff_match.group(1))
    year = 0
    year_match = re.search(r'\b(19\d{2}|20\d{2})\b', title)
    if year_match:
        year = int(year_match.group(1))
    else:
        season = re.search(r'Season primarily used:\s*(19\d{2}|20\d{2})', plain, re.I)
        if season:
            year = int(season.group(1))

    links = []
    for href, label in re.findall(r'<a[^>]+href=["\']([^"\']+)["\'][^>]*>(.*?)</a>', page, re.I | re.S):
        if not re.search(r'\.(pdf|docx)(?:\?|$)', href, re.I):
            continue
        filename = clean(re.sub('<[^>]+>', ' ', label)) or os.path.basename(urlparse(href).path)
        if re.search(r'replacement|all-star|zip', filename, re.I):
            continue
        links.append((urljoin(url, href), filename))

    # Prefer DOCX because it retains answer-line underlining, but keep PDFs when no DOCX exists.
    chosen = {}
    for href, filename in links:
        stem = re.sub(r'\.(pdf|docx)$', '', filename, flags=re.I).lower()
        ext = filename.rsplit('.', 1)[-1].lower()
        if stem not in chosen or ext == 'docx':
            chosen[stem] = (href, filename)
    indexed = archive_metadata(set_id, domain)
    if indexed['difficulty_number']:
        difficulty = PACKET_DIFFICULTY_NAMES.get(indexed['difficulty_number'], difficulty)
        if indexed['level'] == 4 and indexed['difficulty_number'] == 4:
            difficulty = 'Open'

    return {
        'id': str(set_id), 'url': url, 'title': title, 'year': year,
        'packet_difficulty': difficulty, 'level_number': indexed['level'],
        'files': sorted(chosen.values()),
    }


def infer_level(meta):
    if meta.get('level_number') in LEVEL_NAMES:
        return LEVEL_NAMES[meta['level_number']]
    title = clean(meta.get('title', '')).lower()
    difficulty = clean(meta.get('packet_difficulty', '')).lower()
    if re.search(r'\bms\b|middle school', title):
        return 'MS'
    if re.search(r'acf|college|collegiate|nationals|regionals|winter closed|cmst', title):
        return 'College'
    if 'open' in difficulty:
        return 'Open'
    return 'HS'


def import_packet_file(path, meta):
    text = text_from_packet(path)
    rows = []
    for tossup in extract_tossups(text):
        category, subcategory = classify(tossup['question'], tossup['answer'])
        if tossup.get('category'):
            category = tossup['category']
            subcategory = tossup.get('subcategory') or category
        rows.append({
            'type': 'qb',
            'question': tossup['question'],
            'answer': tossup['answer'],
            'category': category,
            'subcategory': subcategory,
            'difficulty': meta.get('difficulty', 'HS'),
            'packet_difficulty': meta.get('packet_difficulty', ''),
            'tournament': meta.get('tournament', ''),
            'year': meta.get('year', 0),
            'round': meta.get('round', ''),
            'num': tossup['num'],
            'source': meta.get('source', ''),
            'qid': 'pkt-' + sha1((meta.get('source', '') + str(meta.get('round', '')) + str(tossup['num']) + tossup['question'])[:500])[:24],
        })
    return rows


def import_quizbowlpackets_set(set_id, limit=0, tempdir=None):
    meta = parse_set_page(set_id)
    rows = []
    level = infer_level(meta)
    own_temp = False
    if tempdir is None:
        tempdir = tempfile.mkdtemp(prefix='protobowl-packets-')
        own_temp = True
    try:
        for file_url, filename in meta['files']:
            suffix = Path(urlparse(file_url).path).suffix or '.pdf'
            local = Path(tempdir) / (sha1(file_url)[:12] + suffix)
            local.write_bytes(fetch(file_url, binary=True))
            packet_meta = {
                'tournament': re.sub(r'^\d{4}\s+', '', meta['title']),
                'year': meta['year'],
                'packet_difficulty': meta['packet_difficulty'],
                'difficulty': level,
                'round': re.sub(r'\.(pdf|docx)$', '', filename, flags=re.I),
                'source': file_url,
            }
            try:
                rows.extend(import_packet_file(local, packet_meta))
            except Exception as exc:
                print('warning: skipping unreadable packet %s: %s' % (filename, exc), file=sys.stderr)
            if limit and len(rows) >= limit:
                return rows[:limit]
    finally:
        if own_temp:
            for item in Path(tempdir).glob('*'):
                try:
                    item.unlink()
                except OSError:
                    pass
            try:
                Path(tempdir).rmdir()
            except OSError:
                pass
    return rows



SUBJECT_WORDS = (
    'literature', 'history', 'science', 'biology', 'chemistry', 'physics', 'math',
    'computer', 'astronomy', 'earth', 'geology', 'art', 'music', 'painting',
    'sculpture', 'architecture', 'opera', 'jazz', 'mythology', 'religion',
    'philosophy', 'economics', 'psychology', 'anthropology', 'sociology',
    'linguistics', 'geography', 'current events', 'pop culture', 'sports',
    'poetry', 'drama', 'fiction', 'film', 'movies', 'television', 'tv', 'arts', 'trash',
    'bible', 'christian', 'judeo', 'islam', 'hindu', 'jewish', 'roman', 'greek',
    'norse', 'egyptian', 'classical', 'romantic', 'modern', 'europe', 'world',
    'american', 'british', 'european', 'asian', 'african', 'opera', 'dance',
    'architecture', 'historiography', 'visual', 'auditory', 'performing'
)


SUBJECT_PATTERN = re.compile(r'\b(?:' + '|'.join(re.escape(word) for word in sorted(SUBJECT_WORDS, key=len, reverse=True)) + r')\b', re.I)
CORE_SUBJECT_WORDS = tuple(word for word in SUBJECT_WORDS if word not in {
    'american', 'british', 'european', 'asian', 'african', 'modern', 'europe', 'world',
    'visual', 'auditory', 'performing', 'classical', 'romantic'
})
CORE_SUBJECT_PATTERN = re.compile(r'\b(?:' + '|'.join(re.escape(word) for word in sorted(CORE_SUBJECT_WORDS, key=len, reverse=True)) + r')\b', re.I)


def has_subject_word(value):
    return bool(SUBJECT_PATTERN.search(value.lower()))


def has_core_subject(value):
    return bool(CORE_SUBJECT_PATTERN.search(value.lower()))


def looks_attribution(value):
    value = value.strip()
    if not value or has_subject_word(value) or len(value) > 42:
        return False
    if value.lower() in {'miscellaneous', 'misc', 'other'}:
        return False
    return bool(re.fullmatch(r"[A-Z][A-Za-z.]*(?:\s+(?:and\s+)?[A-Z][A-Za-z.]*)*(?:\s*\+\s*[A-Z][A-Za-z.]*)*", value))

def titleize_detail(value):
    small = {'and', 'or', 'of', 'the', 'in', 'to', 'for', 'a', 'an'}
    words = []
    for word in re.split(r'(\s+|/)', value):
        if not word or word.isspace() or word == '/':
            words.append(word)
        elif word.lower() in small:
            words.append(word.lower())
        elif re.fullmatch(r'[A-Z]{2,}|\d+.*', word):
            words.append(word)
        else:
            words.append(word[:1].upper() + word[1:].lower())
    return ''.join(words)


def clean_subcategory(value, category=''):
    """Remove packet-writer attribution and category wrappers from detail labels."""
    value = clean(value)
    if not value:
        return ''
    if value == category:
        return value
    value = re.sub(r'[\u2013\u2014]', '-', value)
    value = re.sub(r'\s*-\s*', ' - ', value)
    value = re.sub(r'\s+', ' ', value).strip(' ,;-:')

    # Legacy writers often signed category labels as "A. Keyal, American History"
    # or "Editors, European History". Keep the subject portion, not attribution.
    comma_parts = [part.strip() for part in re.split(r'[,;]', value) if part.strip()]
    generic_parents = {'literature', 'history', 'science', 'fine arts', 'religion', 'mythology', 'philosophy', 'social science', 'geography', 'current events', 'trash'}
    if len(comma_parts) > 1:
        if looks_attribution(comma_parts[0]):
            comma_parts = comma_parts[1:]
        elif len(comma_parts) > 1 and looks_attribution(comma_parts[-1]):
            comma_parts = comma_parts[:-1]
        if len(comma_parts) > 1 and comma_parts[0].lower() in generic_parents and any(has_subject_word(part) for part in comma_parts[1:]):
            comma_parts = comma_parts[1:]
        elif len(comma_parts) > 1 and has_core_subject(comma_parts[0]):
            comma_parts = [comma_parts[0]]
        elif len(comma_parts) > 1 and any(has_subject_word(part) for part in comma_parts[1:]):
            comma_parts = comma_parts[1:]
    value = ', '.join(comma_parts)


    # Labels such as "AF - Science: Biology" put initials before the subject.
    colon_parts = [part.strip() for part in value.split(':') if part.strip()]
    if len(colon_parts) > 1 and has_subject_word(colon_parts[-1]):
        value = colon_parts[-1]
    dash_parts = [part.strip() for part in value.split(' - ') if part.strip()]
    geographic = {'american', 'british', 'european', 'world', 'ancient', 'asian', 'african', 'latin american', 'middle eastern'}
    if len(dash_parts) > 1 and not has_subject_word(dash_parts[0]) and dash_parts[0].lower() not in geographic:
        value = ' - '.join(dash_parts[1:])

    # Strip redundant parent wrappers: "Science - Chemistry" or "RMP - Philosophy".
    wrapper = re.match(r'(?i)^(science|history|literature|pop culture|popular culture|rmp|fine arts|social science|geography|current events)\s+-\s+(.+)$', value)
    if wrapper:
        parent = wrapper.group(1).lower()
        tail = wrapper.group(2).strip()
        if parent in ('pop culture', 'popular culture'):
            value = tail
        elif re.fullmatch(r'(?i)american|british|european|world|ancient|asian|african|latin american|middle eastern', tail):
            family = {'science': 'Science', 'history': 'History', 'literature': 'Literature', 'rmp': '', 'fine arts': 'Fine Arts', 'social science': 'Social Science', 'geography': 'Geography', 'current events': 'Current Events'}[parent]
            value = (tail + ' ' + family).strip() if family else tail
        else:
            value = tail

    # Strip trailing writer attribution when the leading portion is clearly a subject.
    trailing_parts = [part.strip() for part in value.split(' - ') if part.strip()]
    if len(trailing_parts) > 1 and has_subject_word(trailing_parts[0]) and looks_attribution(trailing_parts[-1]):
        value = ' - '.join(trailing_parts[:-1])

    value = re.sub(r'(?i)\bcross,\s*', '', value)
    exact = {
        'pop culture': 'Popular Culture',
        'math': 'Mathematics',
        'painting & sculpture': 'Painting and Sculpture',
        'painting/sculpture': 'Painting and Sculpture',
        'greco - roman mythology': 'Greco-Roman Mythology',
        'us history': 'American History',
        'u.s.': 'American History',
        'u.s. history': 'American History',
        'ce/geo/other/pop culture': 'Other',
        'historiography, and miscellaneous': 'Historiography',
        'greco-roman mythology': 'Greco-Roman Mythology',
    }
    value = exact.get(value.lower(), value)
    value = re.sub(r'\s+', ' ', value).strip(' ,;-:')
    if not value or value.lower() in ('other', 'miscellaneous', 'general', 'general knowledge'):
        return 'Other'
    titled = titleize_detail(value)
    titled = titled.replace('Greco-roman', 'Greco-Roman').replace('Judeo - Christian', 'Judeo-Christian')
    return titled


def canonical_category(category, subcategory=''):
    category = clean(category) or 'Other'
    key = category.lower()
    if key in ('rmp', 'religion mythology philosophy'):
        detail = clean(subcategory).lower()
        if re.search(r'myth|legend|folklore|greco|norse|egyptian', detail):
            return 'Mythology'
        if 'philosoph' in detail:
            return 'Philosophy'
        return 'Religion'
    mapping = {
        'art': 'Fine Arts', 'arts': 'Fine Arts', 'visual arts': 'Fine Arts',
        'music': 'Fine Arts', 'beliefs': 'Religion', 'religion/mythology': 'Religion',
        'myth': 'Mythology', 'thought': 'Philosophy', 'social studies': 'Social Science',
        'pop culture': 'Trash', 'popular culture': 'Trash', 'variety': 'Trash',
        'ce': 'Current Events',
    }
    return mapping.get(key, category)


def canonical_packet_difficulty(value):
    value = clean(value)
    lower = value.lower().replace('-', ' ').replace('_', ' ')
    if not value:
        return ''
    if re.search(r'novice|middle school|\bms\b', lower):
        return 'Novice'
    if re.search(r'easy|introductory|junior', lower):
        return 'Easy'
    if re.search(r'regular|standard|normal|medium', lower):
        return 'Regular'
    if re.search(r'hard|advanced|plus|regional', lower):
        return 'Hard'
    if re.search(r'national|nats', lower):
        return 'Nationals'
    if re.search(r'open|college', lower):
        return 'Open'
    return value[:1].upper() + value[1:]


def normalize_row(row):
    row = dict(row)
    if isinstance(row.get('_id'), dict):
        row['qid'] = row['_id'].get('$oid')
    row['question'] = clean(row.get('question'))
    row['answer'] = normalize_answer(row.get('answer'))
    if 'ANSWER:' in row['answer']:
        raise ValueError('multi-part bonus leakage')
    row['subcategory'] = clean_subcategory(row.get('subcategory') or row.get('category') or 'Other', clean(row.get('category') or '')) or 'Other'
    row['category'] = canonical_category(row.get('category'), row['subcategory'])
    inferred_category, inferred_subcategory = classify(row.get('question', ''), row.get('answer', ''))
    if row['category'] == 'Other' and inferred_category != 'Other':
        row['category'] = inferred_category
    if row['subcategory'] in (row.get('category'), '', 'Other') and inferred_subcategory:
        row['subcategory'] = inferred_subcategory
    row['difficulty'] = clean(row.get('difficulty') or 'HS')
    row['packet_difficulty'] = canonical_packet_difficulty(row.get('packet_difficulty') or '')
    row['tournament'] = clean(row.get('tournament') or 'Unknown tournament')
    row['year'] = int(row.get('year') or 0)
    row['type'] = clean(row.get('type') or 'qb')
    row['qid'] = str(row.get('qid') or row.get('id') or 'q-' + sha1(row['question'] + '\n' + row['answer'])[:24])
    for internal_key in ('_id', 'id', '__v', 'seen', 'fixed'):
        row.pop(internal_key, None)
    return row


def fingerprint(row):
    return sha1(re.sub(r'\W+', '', (row.get('question', '') + '\n' + row.get('answer', '')).lower()))


def read_existing(path):
    if not path.exists():
        return []
    opener = gzip.open if path.suffix == '.gz' else open
    rows = []
    with opener(path, 'rt', encoding='utf-8') as handle:
        for line in handle:
            if line.strip():
                rows.append(json.loads(line))
    return rows


def write_jsonl(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    opener = gzip.open if path.suffix == '.gz' else open
    with opener(path, 'wt', encoding='utf-8') as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False, sort_keys=True, separators=(',', ':')) + '\n')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', default='data/questions.jsonl.gz', help='output JSONL or JSONL.GZ path')
    parser.add_argument('--legacy', action='store_true', help='import legacy protobowl-offline shards')
    parser.add_argument('--legacy-count', type=int, default=31, help='number of legacy shards (default: 31)')
    parser.add_argument('--set', dest='sets', action='append', default=[], help='quizbowlpackets.com set id; may be repeated')
    parser.add_argument('--all-archive', action='store_true', help='queue every public packet-archive set (large; checkpointed)')
    parser.add_argument('--archive-kind', action='append', choices=sorted(ARCHIVE_DOMAINS), help='archive section for bulk import; may be repeated (default: all)')
    parser.add_argument('--quality', choices=('all', 'academic'), default='all', help='bulk archive quality filter; academic keeps mainline all-subject tournaments and excludes side/pop-culture material')
    parser.add_argument('--max-archive-sets', type=int, default=0, help='limit bulk archive import size, useful for tests')
    parser.add_argument('--checkpoint', action='store_true', help='write the output after every completed archive set')
    parser.add_argument('--input', dest='inputs', action='append', default=[], help='local packet file to import')
    parser.add_argument('--tournament', default='', help='metadata for --input imports')
    parser.add_argument('--year', type=int, default=0, help='metadata for --input imports')
    parser.add_argument('--packet-difficulty', default='', help='metadata for --input imports')
    parser.add_argument('--difficulty', default='HS', help='metadata for --input imports (MS/HS/College/Open)')
    parser.add_argument('--limit-per-set', type=int, default=0)
    parser.add_argument('--no-merge', action='store_true', help='replace rather than merge with existing output')
    args = parser.parse_args(argv)

    output = Path(args.output)
    normalized = []
    seen = set()
    skipped = 0

    def add_rows(new_rows):
        nonlocal skipped
        for row in new_rows:
            try:
                row = normalize_row(row)
            except Exception:
                skipped += 1
                continue
            if len(row['question']) < 60 or not row['answer']:
                skipped += 1
                continue
            fp = fingerprint(row)
            if fp in seen:
                skipped += 1
                continue
            seen.add(fp)
            normalized.append(row)

    if not args.no_merge:
        add_rows(read_existing(output))

    if args.legacy:
        for index in range(args.legacy_count):
            url = 'https://neotenic.github.io/protobowl-offline/qb-%d.js' % index
            try:
                shard = parse_legacy_shard(url)
                print('legacy shard %d: %d questions' % (index, len(shard)))
                add_rows(shard)
            except Exception as exc:
                print('warning: legacy shard %d failed: %s' % (index, exc), file=sys.stderr)

    set_ids = []
    for value in args.sets:
        try:
            set_ids.append(int(value))
        except ValueError:
            print('warning: ignoring invalid set id %r' % value, file=sys.stderr)

    if args.all_archive or args.archive_kind:
        archive_ids = archive_set_ids(args.archive_kind, quality=args.quality)
        if args.max_archive_sets:
            archive_ids = archive_ids[:args.max_archive_sets]
        already = set(set_ids)
        set_ids.extend(set_id for set_id in archive_ids if set_id not in already)
        print('archive queue: %d sets (%s quality)' % (len(archive_ids), args.quality))

    write_checkpoints = args.checkpoint or args.all_archive or bool(args.archive_kind)
    with tempfile.TemporaryDirectory(prefix='protobowl-import-') as tempdir:
        for index, set_id in enumerate(set_ids, 1):
            try:
                imported = import_quizbowlpackets_set(set_id, args.limit_per_set, tempdir)
                print('set %s (%d/%d): %d tossups' % (set_id, index, len(set_ids), len(imported)))
                add_rows(imported)
                if write_checkpoints:
                    write_jsonl(output, normalized)
            except Exception as exc:
                print('warning: set %s failed: %s' % (set_id, exc), file=sys.stderr)

    for input_path in args.inputs:
        imported = import_packet_file(input_path, {
            'tournament': args.tournament or Path(input_path).stem,
            'year': args.year,
            'packet_difficulty': args.packet_difficulty,
            'difficulty': args.difficulty,
            'round': Path(input_path).stem,
            'source': str(input_path),
        })
        print('%s: %d tossups' % (input_path, len(imported)))
        add_rows(imported)

    write_jsonl(output, normalized)
    print('wrote %d unique questions to %s (%d duplicates/invalid skipped)' % (len(normalized), output, skipped))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
