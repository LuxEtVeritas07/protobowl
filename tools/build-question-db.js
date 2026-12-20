#!/usr/bin/env node
/*
 * Build the compressed local question database.
 *
 * Default input is the historical Protobowl offline corpus (about 30k
 * tournament questions). Additional normalized or raw questions can be merged
 * from JSON arrays or JSONL files passed after --merge.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const https = require('https');
const QuestionUtils = require('../shared/question-utils');

const ROOT = path.resolve(__dirname, '..');
const OUT = path.join(ROOT, 'data', 'questions.jsonl.gz');
const CACHE = path.join(ROOT, 'data', '.source-cache');
const FILE_COUNT = 31;

function download(url, dest) {
	return new Promise((resolve, reject) => {
		const file = fs.createWriteStream(dest);
		https.get(url, (res) => {
			if (res.statusCode !== 200) {
				res.resume();
				reject(new Error(`${url}: HTTP ${res.statusCode}`));
				return;
			}
			res.pipe(file);
			file.on('finish', () => file.close(resolve));
		}).on('error', reject);
	});
}

async function sourceFile(index) {
	fs.mkdirSync(CACHE, { recursive: true });
	const dest = path.join(CACHE, `qb-${index}.js`);
	if (!fs.existsSync(dest) || fs.statSync(dest).size < 1000) {
		await download(`https://neotenic.github.io/protobowl-offline/qb-${index}.js`, dest);
	}
	return dest;
}

function parseLegacyObjects(text) {
	const out = [];
	for (let line of text.split(/\r?\n/)) {
		line = line.trim();
		if (line[0] === ',') line = line.slice(1).trim();
		if (line[line.length - 1] === ',') line = line.slice(0, -1);
		if (line[0] !== '{') continue;
		out.push(JSON.parse(line));
	}
	return out;
}

function readMergedFile(file) {
	const text = fs.readFileSync(file, 'utf8');
	const trimmed = text.trim();
	if (!trimmed) return [];
	if (trimmed[0] === '[') return JSON.parse(trimmed);
	return trimmed.split(/\r?\n/).filter(Boolean).map((line) => JSON.parse(line));
}

function fingerprint(question) {
	const q = QuestionUtils.stripDiacritics(question.question || '')
		.toLowerCase().replace(/[^a-z0-9]+/g, '').slice(0, 240);
	const a = QuestionUtils.canonicalAnswerKey(question.answer || '').replace(/\s+/g, '').slice(0, 120);
	return `${q}:${a}`;
}

async function main() {
	const args = process.argv.slice(2);
	const mergeIndex = args.indexOf('--merge');
	const noDefault = args.includes('--no-default-corpus');
	const mergeFiles = mergeIndex === -1 ? [] : args.slice(mergeIndex + 1).filter((arg) => arg !== '--no-default-corpus');
	const raw = [];

	if (!noDefault) {
		for (let i = 0; i < FILE_COUNT; i++) {
			const file = await sourceFile(i);
			raw.push(...parseLegacyObjects(fs.readFileSync(file, 'utf8')));
		}
	}
	for (const file of mergeFiles) raw.push(...readMergedFile(file));

	const seen = new Set();
	const normalized = [];
	let duplicates = 0;
	let invalid = 0;
	for (const item of raw) {
		const question = QuestionUtils.normalizeQuestion(item);
		if (!question.question || !question.answer) {
			invalid++;
			continue;
		}
		const key = fingerprint(question);
		if (seen.has(key)) {
			duplicates++;
			continue;
		}
		seen.add(key);
		if (!question.qid) question.qid = `local-${normalized.length + 1}`;
		normalized.push(question);
	}

	normalized.sort((a, b) => {
		const ay = a.year || 0;
		const by = b.year || 0;
		if (ay !== by) return ay - by;
		return String(a.tournament).localeCompare(String(b.tournament)) || String(a.qid).localeCompare(String(b.qid));
	});

	const jsonl = normalized.map((question) => JSON.stringify(question)).join('\n') + '\n';
	fs.mkdirSync(path.dirname(OUT), { recursive: true });
	fs.writeFileSync(OUT, zlib.gzipSync(Buffer.from(jsonl, 'utf8'), { level: 9 }));
	console.log(`wrote ${normalized.length} questions to ${path.relative(ROOT, OUT)} (${(fs.statSync(OUT).size / 1024 / 1024).toFixed(1)} MiB compressed; ${duplicates} duplicates, ${invalid} invalid skipped)`);
}

main().catch((err) => {
	console.error(err.stack || err);
	process.exit(1);
});
