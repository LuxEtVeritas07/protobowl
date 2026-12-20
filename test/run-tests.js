#!/usr/bin/env node
'use strict';

const assert = require('assert');
const fs = require('fs');
const zlib = require('zlib');
const path = require('path');

try {
	require('coffee-script');
} catch (err) {
	require('../tools/node_modules/coffee-script');
}

const { checkAnswer } = require('../shared/checker2.coffee');
const QuestionUtils = require('../shared/question-utils');
const { QuizRoom } = require('../shared/room.coffee');

function check(guess, answer) {
	return checkAnswer(guess, answer, '');
}

const accepts = [
	['the crucible', '{The Crucible}'],
	['curcible', '{The Crucible}'],
	["shay's rebellion", '{Shays’ Rebellion}'],
	['jai alai', '{jai alai} (HI-ah-LIE)'],
	['13 ways of looking at a blackbird', '{Thirteen Ways of Looking at a Blackbird}'],
	['war and peace', '{War and Peace}'],
	['feynman', '{Richard Feynman}'],
	['fineman', '{Richard Feynman}'],
	['locke', '{John Locke}'],
	['e flat', '{E flat}'],
	['1852', '{1852}'],
	['ram', '{RAM} [or {random-access memory}; prompt on memory]']
];

for (const [guess, answer] of accepts) {
	assert.strictEqual(check(guess, answer), true, `should accept ${guess} for ${answer}`);
}

const rejects = [
	['science', '{scientology}'],
	['scientology', '{science}'],
	['nicolas cage', '{John Cage}'],
	['hernando cortes', '{Hernan Cortes de Monroy y Pizarro}'],
	['1856', '{1852}'],
	['tree', '{RAM} [or {random-access memory}; prompt on memory]']
];

for (const [guess, answer] of rejects) {
	assert.strictEqual(check(guess, answer), false, `should reject ${guess} for ${answer}`);
}

assert.strictEqual(check('memory', '{RAM} [or {random-access memory}; prompt on memory]'), 'prompt', 'directive should prompt');
assert.notStrictEqual(check('war', '{War and Peace}'), true, 'partial title must not be accepted outright');
assert.notStrictEqual(check('b flat', '{E flat}'), true, 'wrong musical key must not be accepted outright');

const normalized = QuestionUtils.normalizeQuestion({
	answer: '{Example Answer} (eg-zam-PUL)',
	question: '  Example   question ',
	category: 'American Literature',
	difficulty: 'College',
	tournament: 'ACF Nationals',
	year: '2020'
});
assert.strictEqual(normalized.category, 'Literature');
assert.strictEqual(normalized.difficulty, 'College Nationals');
assert.strictEqual(normalized.year, 2020);
assert(!/eg-zam/i.test(normalized.answer), 'pronunciation guide should be removed');

assert(QuestionUtils.questionMatchesFilters(normalized, {
	category: 'Literature',
	difficulty: 'College',
	difficultyMode: 'min',
	yearMin: 2019,
	yearMax: 2021
}));
assert(!QuestionUtils.questionMatchesFilters(normalized, { yearMax: 2019 }));

const dbPath = path.join(__dirname, '..', 'data', 'questions.jsonl.gz');
assert(fs.existsSync(dbPath), 'bundled compressed question database is missing');
const rows = zlib.gunzipSync(fs.readFileSync(dbPath)).toString('utf8').trim().split('\n');
assert(rows.length >= 25000, `expected a large bundled corpus, got ${rows.length}`);
const categories = new Set();
const difficulties = new Set();
const tournaments = new Set();
let minYear = Infinity;
let maxYear = -Infinity;
for (const line of rows) {
	const q = JSON.parse(line);
	categories.add(q.category);
	difficulties.add(q.difficulty);
	tournaments.add(q.tournament);
	minYear = Math.min(minYear, q.year || minYear);
	maxYear = Math.max(maxYear, q.year || maxYear);
	assert(q.question && q.answer && q.qid, 'question rows must be complete');
}
assert(categories.has('Literature') && categories.has('Science') && categories.has('Social Science'));
assert(difficulties.has('MS') && difficulties.has('HS') && difficulties.has('College') && difficulties.has('Open'));
assert(tournaments.size > 50, 'packet metadata should be diverse');
assert(minYear <= 2006 && maxYear >= 2011, 'year metadata should be present');

const room = new QuizRoom('test');
room.question = 'question text';
room.answer = 'secret answer';
room.end_time = room.time() + 5000;
let payload = null;
room.emit = (name, data) => { if (name === 'sync') payload = data; };
room.sync(3);
assert.strictEqual(payload.answer, undefined, 'active answers must not synchronize to clients');
room.end_time = room.time() - 1;
room.sync(3);
assert.strictEqual(payload.answer, 'secret answer', 'finished answers must synchronize');


const local = require('../server/local.coffee');
process.env.PROTOBOWL_ROOMS = '/tmp/protobowl-test-rooms.json';
try { fs.unlinkSync(process.env.PROTOBOWL_ROOMS); } catch (err) {}
local.initialize_remote();
local.ready(() => {
	local.count_questions('scibowl', 'HS', null, (scienceCount) => {
		assert(scienceCount > 1000, 'scibowl should expose science questions');
	});
	local.count_questions('qb', 'HS', { Science: 1, Literature: 1 }, (distributionCount) => {
		assert(distributionCount > 1000, 'custom distributions should count all selected categories');
	});
	const archived = new QuizRoom('persistence-test');
	archived.difficulty = 'HS';
	local.archiveRoom(archived, () => {
		local.loadRoom('persistence-test', (restored) => {
			assert(restored && restored.name === 'persistence-test' && restored.difficulty === 'HS', 'local rooms should persist');
			local.removeRoom('persistence-test');
		});
	});
});

console.log(`ok - ${rows.length} bundled questions, answer checker, filters, metadata, and answer secrecy, scibowl, and persistence`);
