# Local question corpus

`questions.jsonl.gz` is a gzip-compressed newline-delimited JSON corpus derived
from the public [`neotenic/protobowl-offline`](https://github.com/neotenic/protobowl-offline)
question pack. The build script deduplicates questions, removes mutable server
statistics, canonicalizes categories and education levels, and adds a heuristic
`packet_difficulty` field (`Novice`, `Regular`, `Hard`, or `Expert`).

Rebuild it with:

```sh
python3 tools/build_question_corpus.py --output data/questions.jsonl.gz
```

The script downloads only the 31 published `qb-*.js` chunks when no source is
provided. To use a different corpus, pass JSONL or JSONL.gz with the same
question schema through `--source`, or set `PROTOBOWL_QUESTIONS` to its path at
runtime. Question text remains owned by its original packet authors and
tournament organizations; replace this corpus if your deployment requires a
different license or content policy.
