#!/usr/bin/env node
/*
 * Convert plain-text-ish quizbowl packets to normalized JSONL for merging
 * into data/questions.jsonl.gz. Supports .txt/.md directly, .docx through
 * unzip, and .pdf through pdftotext when those system tools are installed.
 *
 * Example:
 *   node tools/import-packets.js --tournament "Example Open" --year 2024 \
 *     --difficulty Open --output example.jsonl packet.docx
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const execFileSync = require('child_process').execFileSync;
const QuestionUtils = require('../shared/question-utils');

function optionValue(args, name) {
	const index = args.indexOf(name);
	return index === -1 ? null : args[index + 1];
}

function positionalArgs(args) {
	const out = [];
	for (let i = 0; i < args.length; i++) {
		if (args[i][0] === '-') i++;
		else out.push(args[i]);
	}
	return out;
}

function xmlText(xml) {
	return xml
		.replace(/<w:tab[^>]*>/g, '\t')
		.replace(/<w:br[^>]*>/g, '\n')
		.replace(/<\/w:p>/g, '\n')
		.replace(/<[^>]+>/g, '')
		.replace(/&lt;/g, '<')
		.replace(/&gt;/g, '>')
		.replace(/&amp;/g, '&')
		.replace(/&quot;/g, '"')
		.replace(/&apos;/g, "'");
}

function extractText(file) {
	const ext = path.extname(file).toLowerCase();
	if (ext === '.docx') {
		return xmlText(execFileSync('unzip', ['-p', file, 'word/document.xml'], { encoding: 'utf8', maxBuffer: 50 * 1024 * 1024 }));
	}
	if (ext === '.pdf') {
		return execFileSync('pdftotext', ['-layout', file, '-'], { encoding: 'utf8', maxBuffer: 50 * 1024 * 1024 });
	}
	return fs.readFileSync(file, 'utf8');
}

function normalizePacketText(text) {
	return text
		.replace(/\r/g, '')
		.replace(/[ \t]+\n/g, '\n')
		.replace(/\n{3,}/g, '\n\n');
}

function parseTossups(text) {
	const questions = [];
	const pattern = /(?:^|\n)\s*(\d{1,2})[.)]\s+([\s\S]*?)\n\s*(?:ANSWER|Answer)\s*:\s*([^\n]+)/g;
	let match;
	while ((match = pattern.exec(text))) {
		const num = parseInt(match[1], 10);
		const question = QuestionUtils.cleanQuestionText(match[2]);
		const answer = QuestionUtils.cleanAnswerText(match[3]);
		if (question.length < 80) continue;
		if (/for 10 points each|bonuses?|tiebreaker/i.test(question) && !/for 10 points/i.test(question)) continue;
		questions.push({ num, question, answer });
	}
	return questions;
}

function sha1(text) {
	return crypto.createHash('sha1').update(text).digest('hex');
}

function main() {
	const args = process.argv.slice(2);
	const files = positionalArgs(args);
	const output = optionValue(args, '--output');
	if (!files.length || !output) {
		console.error('usage: node tools/import-packets.js --tournament NAME --year YEAR --difficulty LEVEL --output OUT.jsonl packet[.txt|.docx|.pdf] ...');
		process.exit(2);
	}

	const metadata = {
		tournament: optionValue(args, '--tournament') || '',
		year: parseInt(optionValue(args, '--year'), 10) || null,
		difficulty: optionValue(args, '--difficulty') || '',
		category: optionValue(args, '--category') || '',
		type: 'qb'
	};

	const rows = [];
	for (const file of files) {
		const round = path.basename(file).replace(/\.[^.]+$/, '');
		const parsed = parseTossups(normalizePacketText(extractText(file)));
		for (const item of parsed) {
			const question = QuestionUtils.normalizeQuestion(Object.assign({}, metadata, item, { round }));
			question.qid = `packet-${sha1(`${question.tournament}|${question.round}|${question.num}|${question.question}`).slice(0, 24)}`;
			rows.push(question);
		}
		console.error(`${path.basename(file)}: ${parsed.length} tossups`);
	}

	fs.writeFileSync(output, rows.map((row) => JSON.stringify(row)).join('\n') + '\n');
	console.error(`wrote ${rows.length} questions to ${output}`);
	console.error('merge them with: node tools/build-question-db.js --merge ' + output);
}

main();
