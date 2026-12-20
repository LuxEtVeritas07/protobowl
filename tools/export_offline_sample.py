#!/usr/bin/env python3
"""Export a compact deterministic offline question sample for self-hosted use."""
import argparse
import gzip
import json
import random
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--input', default='data/questions.jsonl.gz')
    parser.add_argument('--output-dir', default='client/static/offline')
    parser.add_argument('--count', type=int, default=2000)
    parser.add_argument('--shard-size', type=int, default=1000)
    args = parser.parse_args()

    source = Path(args.input)
    opener = gzip.open if source.suffix == '.gz' else open
    rows = []
    with opener(source, 'rt', encoding='utf-8') as handle:
        for line in handle:
            if line.strip():
                rows.append(json.loads(line))
    rows.sort(key=lambda row: (
        row.get('category', ''), row.get('difficulty', ''), row.get('tournament', ''),
        row.get('year', 0), row.get('round', ''), row.get('num', 0)
    ))
    count = min(args.count, len(rows))
    step = len(rows) / count
    sample = [rows[int(i * step)] for i in range(count)]
    random.Random(20261220).shuffle(sample)

    output_dir = Path(args.output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    shards = (len(sample) + args.shard_size - 1) // args.shard_size
    for shard in range(shards):
        exported = []
        for row in sample[shard * args.shard_size:(shard + 1) * args.shard_size]:
            exported.append({
                '_id': {'$oid': row['qid']},
                'answer': row['answer'],
                'category': row['category'],
                'difficulty': row['difficulty'],
                'num': row.get('num', 0),
                'question': row['question'],
                'round': row.get('round', ''),
                'tournament': row['tournament'],
                'type': 'qb',
                'year': row.get('year', 0),
            })
        text = (
            'window.QUESTION_DB = window.QUESTION_DB || {};\n'
            'window.QUESTION_DB[%d] = ' % shard
            + json.dumps(exported, ensure_ascii=False, separators=(',', ':'))
            + ';\n'
        )
        (output_dir / ('qb-%d.js' % shard)).write_text(text, encoding='utf-8')
    print('exported %d offline questions in %d shards' % (len(sample), shards))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
