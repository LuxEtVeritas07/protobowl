'use strict';

var fs = require('fs');
var path = require('path');
var zlib = require('zlib');
var crypto = require('crypto');

var sqliteModule = null;
try {
	sqliteModule = require('node:sqlite');
} catch (err) {
	sqliteModule = null;
}

var questions = [];
var poolCache = {};
var initialized = false;
var db = null;
var useSqlite = false;
var statementCache = {};

var CATEGORY_ORDER = [
	'Literature', 'History', 'Science', 'Fine Arts', 'Religion', 'Mythology',
	'Philosophy', 'Social Science', 'Geography', 'Trash', 'Current Events', 'Other'
];

var DIFFICULTY_ORDER = ['MS', 'HS', 'College', 'Open'];
var PACKET_DIFFICULTY_ORDER = {
	'novice': 1,
	'easy': 2,
	'regular': 3,
	'standard': 3,
	'hard': 4,
	'nationals': 5,
	'national': 5,
	'open': 6
};

var UPDATE_FIELDS = ['tags', 'answer', 'fixed', 'category', 'subcategory', 'difficulty', 'packet_difficulty'];

function canonical(text) {
	return String(text || '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').replace(/\s+/g, ' ').trim();
}

function cleanWhitespace(text) {
	return String(text || '').replace(/\s+/g, ' ').trim();
}

function normalizeCategory(category, subcategory) {
	category = cleanWhitespace(category);
	var key = category.toLowerCase();
	if (key === 'rmp' || key === 'religion mythology philosophy') {
		var detail = cleanWhitespace(subcategory).toLowerCase();
		if (/myth|legend|folklore|greco|norse|egyptian/.test(detail)) return 'Mythology';
		if (/philosoph/.test(detail)) return 'Philosophy';
		return 'Religion';
	}
	var map = {
		'art': 'Fine Arts',
		'arts': 'Fine Arts',
		'visual arts': 'Fine Arts',
		'music': 'Fine Arts',
		'beliefs': 'Religion',
		'religion/mythology': 'Religion',
		'myth': 'Mythology',
		'thought': 'Philosophy',
		'social studies': 'Social Science',
		'pop culture': 'Trash',
		'popular culture': 'Trash',
		'variety': 'Trash',
		'current events': 'Current Events',
		'ce': 'Current Events',
		'': 'Other'
	};
	return map[key] || category || 'Other';
}

function canonicalSubcategory(subcategory, category) {
	subcategory = cleanWhitespace(subcategory);
	if (!subcategory) return normalizeCategory(category);
	return subcategory;
}

function normalizePacketDifficulty(value) {
	value = cleanWhitespace(value);
	if (!value) return '';
	var lower = value.toLowerCase().replace(/[-_]+/g, ' ');
	if (/novice|middle school|ms\b/.test(lower)) return 'Novice';
	if (/easy|introductory|junior/.test(lower)) return 'Easy';
	if (/regular|standard|normal|medium/.test(lower)) return 'Regular';
	if (/hard|advanced|plus/.test(lower)) return 'Hard';
	if (/national|nats/.test(lower)) return 'Nationals';
	if (/open|college/.test(lower)) return 'Open';
	return value.charAt(0).toUpperCase() + value.slice(1);
}

function stableStringify(value) {
	if (!value || typeof value !== 'object') return JSON.stringify(value);
	if (Array.isArray(value)) return '[' + value.map(stableStringify).join(',') + ']';
	var keys = Object.keys(value).sort();
	return '{' + keys.map(function(key) {
		return JSON.stringify(key) + ':' + stableStringify(value[key]);
	}).join(',') + '}';
}

function questionId(question) {
	var original = question.qid || question.id;
	if (!original && question._id) original = question._id.$oid || question._id.oid || question._id;
	if (original) return String(original);
	return crypto.createHash('sha1').update((question.question || '') + '\n' + (question.answer || '')).digest('hex');
}

function normalizeQuestion(raw) {
	var q = {};
	for (var key in raw) {
		if (Object.prototype.hasOwnProperty.call(raw, key)) q[key] = raw[key];
	}
	q.qid = questionId(raw);
	q.type = cleanWhitespace(raw.type || 'qb') || 'qb';
	q.subcategory = canonicalSubcategory(raw.subcategory || raw.subCategory || raw.category_detail || raw.categoryDetail, raw.category);
	q.category = normalizeCategory(raw.category || raw.parent_category || raw.parentCategory, q.subcategory);
	q.difficulty = cleanWhitespace(raw.difficulty || raw.level || 'HS') || 'HS';
	q.packet_difficulty = normalizePacketDifficulty(raw.packet_difficulty || raw.packetDifficulty || raw.set_difficulty || raw.setDifficulty || '');
	q.tournament = cleanWhitespace(raw.tournament || raw.set || raw.set_name || raw.setName || 'Unknown tournament');
	q.year = parseInt(raw.year, 10) || 0;
	q.round = cleanWhitespace(raw.round || raw.packet || '');
	q.num = parseInt(raw.num || raw.number, 10) || 0;
	q.question = cleanWhitespace(raw.question || raw.tossup || '');
	q.answer = cleanWhitespace(raw.answer || raw.answerline || '');
	q.inc_random = typeof raw.inc_random === 'number' ? raw.inc_random : Math.random() * 100;
	q.tags = Array.isArray(raw.tags) ? raw.tags : [];
	q.source = cleanWhitespace(raw.source || '');
	return q;
}

function readQuestionFile(file) {
	var text;
	if (/\.gz$/.test(file)) {
		text = zlib.gunzipSync(fs.readFileSync(file)).toString('utf8');
	} else {
		text = fs.readFileSync(file, 'utf8');
	}
	var rows;
	if (/\.jsonl(\.gz)?$/.test(file)) {
		rows = text.split(/\r?\n/).filter(Boolean).map(function(line) { return JSON.parse(line); });
	} else {
		rows = JSON.parse(text);
	}
	return rows.map(normalizeQuestion).filter(function(q) {
		return q.question && q.answer;
	});
}

function dataDir() {
	return process.env.PROTOBOWL_DATA_DIR || path.join(process.cwd(), 'data');
}

function dataFileCandidates() {
	var configured = process.env.PROTOBOWL_QUESTIONS;
	var candidates = configured ? [configured] : [];
	var defaultDataDir = path.join(process.cwd(), 'data');
	['questions.jsonl.gz', 'questions.jsonl', 'questions.json', 'questions.starter.jsonl'].forEach(function(name) {
		candidates.push(path.join(dataDir(), name));
		if (dataDir() !== defaultDataDir) candidates.push(path.join(defaultDataDir, name));
	});
	return candidates;
}

function selectDataFile() {
	var candidates = dataFileCandidates();
	for (var i = 0; i < candidates.length; i++) {
		if (candidates[i] && fs.existsSync(candidates[i])) return candidates[i];
	}
	return null;
}

function correctionsFile() {
	return path.join(dataDir(), 'corrections.jsonl');
}

function dedupeHash(q) {
	return crypto.createHash('sha1').update((q.question + '\n' + q.answer).toLowerCase()).digest('hex');
}

function copyQuestion(q) {
	var copy = {};
	for (var key in q) copy[key] = q[key];
	return copy;
}

function rowToQuestion(row) {
	if (!row) return null;
	var q = {};
	for (var key in row) {
		if (key !== 'id' && key !== 'dedupe') q[key] = row[key];
	}
	try {
		q.tags = JSON.parse(row.tags || '[]');
	} catch (err) {
		q.tags = [];
	}
	return q;
}

function sqliteFile() {
	return path.join(dataDir(), 'questions.sqlite');
}

function prepare(sql) {
	if (!statementCache[sql]) statementCache[sql] = db.prepare(sql);
	return statementCache[sql];
}

function createSchema() {
	db.exec(`
		CREATE TABLE IF NOT EXISTS questions (
			id INTEGER PRIMARY KEY,
			qid TEXT NOT NULL,
			dedupe TEXT NOT NULL UNIQUE,
			type TEXT,
			category TEXT,
			subcategory TEXT,
			difficulty TEXT,
			packet_difficulty TEXT,
			tournament TEXT,
			year INTEGER,
			round TEXT,
			num INTEGER,
			question TEXT,
			answer TEXT,
			inc_random REAL,
			tags TEXT,
			source TEXT,
			fixed INTEGER
		);
		CREATE INDEX IF NOT EXISTS questions_difficulty_idx ON questions(difficulty);
		CREATE INDEX IF NOT EXISTS questions_category_idx ON questions(category);
		CREATE INDEX IF NOT EXISTS questions_subcategory_idx ON questions(subcategory);
		CREATE INDEX IF NOT EXISTS questions_packet_difficulty_idx ON questions(packet_difficulty);
		CREATE INDEX IF NOT EXISTS questions_year_idx ON questions(year);
		CREATE INDEX IF NOT EXISTS questions_tournament_idx ON questions(tournament);
		CREATE INDEX IF NOT EXISTS questions_qid_idx ON questions(qid);
		CREATE TABLE IF NOT EXISTS question_store_meta (key TEXT PRIMARY KEY, value TEXT);
	`);
}

function metaValue(key) {
	var row = prepare('SELECT value FROM question_store_meta WHERE key = ?').get(key);
	return row ? row.value : null;
}

function setMetaValue(key, value) {
	prepare('INSERT OR REPLACE INTO question_store_meta(key, value) VALUES (?, ?)').run(key, String(value));
}

function rebuildSqlite(file, rows) {
	console.log('building sqlite question index from ' + file);
	statementCache = {};
	db.exec('PRAGMA journal_mode = WAL');
	db.exec('PRAGMA synchronous = NORMAL');
	db.exec('BEGIN IMMEDIATE');
	try {
		db.exec('DELETE FROM questions');
		var insert = db.prepare(`INSERT OR IGNORE INTO questions
			(qid, dedupe, type, category, subcategory, difficulty, packet_difficulty, tournament, year, round, num, question, answer, inc_random, tags, source, fixed)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`);
		for (var i = 0; i < rows.length; i++) {
			var q = rows[i];
			insert.run(
				q.qid,
				dedupeHash(q),
				q.type,
				q.category,
				q.subcategory,
				q.difficulty,
				q.packet_difficulty,
				q.tournament,
				q.year,
				q.round,
				q.num,
				q.question,
				q.answer,
				q.inc_random,
				JSON.stringify(q.tags || []),
				q.source,
				q.fixed || null
			);
		}
		var stat = fs.statSync(file);
		setMetaValue('source_signature', [file, stat.size, Math.floor(stat.mtimeMs / 1000)].join(':'));
		db.exec('COMMIT');
	} catch (err) {
		try { db.exec('ROLLBACK'); } catch (rollbackErr) {}
		throw err;
	}
}

function initializeSqlite(file) {
	fs.mkdirSync(dataDir(), { recursive: true });
	db = new sqliteModule.DatabaseSync(sqliteFile());
	createSchema();
	var stat = fs.statSync(file);
	var signature = [file, stat.size, Math.floor(stat.mtimeMs / 1000)].join(':');
	var count = prepare('SELECT COUNT(*) AS count FROM questions').get().count;
	if (metaValue('source_signature') !== signature || !count) {
		rebuildSqlite(file, readQuestionFile(file));
		count = prepare('SELECT COUNT(*) AS count FROM questions').get().count;
	}
	applyCorrections();
	useSqlite = true;
	initialized = true;
	console.log('question store ready: ' + count + ' sqlite questions');
}

function initializeMemory(file) {
	var loaded = [];
	if (file) {
		try {
			loaded = readQuestionFile(file);
			console.log('loaded ' + loaded.length + ' questions from ' + file);
		} catch (err) {
			console.error('failed loading questions from ' + file + ': ' + err.message);
		}
	}
	var seen = {};
	var deduped = [];
	for (var j = 0; j < loaded.length; j++) {
		var q = loaded[j];
		var fingerprint = dedupeHash(q);
		if (seen[fingerprint]) continue;
		seen[fingerprint] = true;
		deduped.push(q);
	}
	questions = deduped;
	applyCorrections();
	poolCache = {};
	useSqlite = false;
	initialized = true;
	console.log('question store ready: ' + questions.length + ' in-memory questions' + (sqliteModule ? ' (sqlite fallback)' : ''));
}

function initializeRemote(cb) {
	if (initialized) {
		if (cb) cb();
		return;
	}
	try {
		var file = selectDataFile();
		if (file && sqliteModule) initializeSqlite(file);
		else initializeMemory(file);
	} catch (err) {
		console.error('sqlite question initialization failed; falling back to memory', err);
		try {
			if (db) db.close();
		} catch (closeErr) {}
		db = null;
		statementCache = {};
		initializeMemory(selectDataFile());
	}
	if (cb) cb();
}

function ready(fn) {
	if (initialized) return fn();
	initializeRemote(fn);
}

function ordered(valuesList, preferred) {
	var rank = {};
	preferred.forEach(function(item, index) { rank[item] = index; });
	return valuesList.sort(function(a, b) {
		var ar = Object.prototype.hasOwnProperty.call(rank, a) ? rank[a] : preferred.length + 1;
		var br = Object.prototype.hasOwnProperty.call(rank, b) ? rank[b] : preferred.length + 1;
		if (ar !== br) return ar - br;
		return String(a).localeCompare(String(b));
	});
}

function packetDifficultySort(valuesList) {
	return valuesList.sort(function(a, b) {
		var ar = PACKET_DIFFICULTY_ORDER[String(a).toLowerCase()] || 99;
		var br = PACKET_DIFFICULTY_ORDER[String(b).toLowerCase()] || 99;
		if (ar !== br) return ar - br;
		return String(a).localeCompare(String(b));
	});
}

function memoryValues(prop) {
	var found = {};
	questions.forEach(function(q) {
		if (q[prop]) found[q[prop]] = true;
	});
	return Object.keys(found);
}

function sqlValues(prop) {
	if (!/^[a-z_]+$/.test(prop)) return [];
	return prepare('SELECT DISTINCT ' + prop + ' AS value FROM questions WHERE ' + prop + " != '' ORDER BY " + prop).all().map(function(row) {
		return row.value;
	});
}

function values(prop) {
	return useSqlite ? sqlValues(prop) : memoryValues(prop);
}

function categoryMatches(q, category) {
	if (!category) return true;
	if (typeof category === 'string') return q.category === category;
	if (typeof category === 'object') return !!category[q.category];
	return true;
}

function memoryMatches(q, diff, category, extra) {
	extra = extra || {};
	if (diff && q.difficulty !== diff) return false;
	if (!categoryMatches(q, category)) return false;
	if (extra.packet_difficulty && q.packet_difficulty !== normalizePacketDifficulty(extra.packet_difficulty)) return false;
	if (extra.subcategory && q.subcategory !== extra.subcategory) return false;
	if (extra.year_min && q.year && q.year < parseInt(extra.year_min, 10)) return false;
	if (extra.year_max && q.year && q.year > parseInt(extra.year_max, 10)) return false;
	if (extra.tournament && q.tournament !== extra.tournament) return false;
	if (extra.search_term) {
		var haystack = canonical(q.question + ' ' + q.answer + ' ' + q.category + ' ' + q.subcategory);
		var terms = canonical(extra.search_term).split(' ').filter(Boolean);
		for (var ti = 0; ti < terms.length; ti++) {
			if (haystack.indexOf(terms[ti]) === -1) return false;
		}
	}
	return true;
}

function memoryFilterQuestions(diff, category, extra) {
	return questions.filter(function(q) { return memoryMatches(q, diff, category, extra); });
}

function cacheKey(type, diff, category, extra) {
	return stableStringify({
		type: type || 'qb',
		difficulty: diff || '',
		category: category || '',
		packet_difficulty: extra && extra.packet_difficulty || '',
		subcategory: extra && extra.subcategory || '',
		year_min: extra && extra.year_min || 0,
		year_max: extra && extra.year_max || 0,
		tournament: extra && extra.tournament || '',
		search_term: extra && extra.search_term || ''
	});
}

function memoryPoolFor(type, diff, category, extra) {
	var key = cacheKey(type, diff, category, extra);
	if (!poolCache[key]) poolCache[key] = memoryFilterQuestions(diff, category, extra);
	return poolCache[key];
}

function escapeLike(text) {
	return String(text).replace(/[\\%_]/g, function(ch) { return '\\' + ch; });
}

function sqlCriteria(type, diff, category, extra) {
	extra = extra || {};
	var where = ['type = ?'];
	var params = [type || 'qb'];
	if (diff) {
		where.push('difficulty = ?');
		params.push(diff);
	}
	if (category && typeof category === 'string') {
		where.push('category = ?');
		params.push(category);
	}
	if (extra.packet_difficulty) {
		where.push('packet_difficulty = ?');
		params.push(normalizePacketDifficulty(extra.packet_difficulty));
	}
	if (extra.subcategory) {
		where.push('subcategory = ?');
		params.push(extra.subcategory);
	}
	if (extra.tournament) {
		where.push('tournament = ?');
		params.push(extra.tournament);
	}
	if (extra.year_min) {
		where.push('(year = 0 OR year >= ?)');
		params.push(parseInt(extra.year_min, 10));
	}
	if (extra.year_max) {
		where.push('(year = 0 OR year <= ?)');
		params.push(parseInt(extra.year_max, 10));
	}
	if (extra.search_term) {
		var terms = canonical(extra.search_term).split(' ').filter(Boolean);
		terms.forEach(function(term) {
			where.push("lower(question || ' ' || answer || ' ' || category || ' ' || subcategory) LIKE ? ESCAPE '\\'");
			params.push('%' + escapeLike(term) + '%');
		});
	}
	return { where: where.join(' AND '), params: params };
}

function sqlCount(type, diff, category, extra) {
	var criteria = sqlCriteria(type, diff, category, extra);
	var countSql = 'SELECT COUNT(*) AS count FROM questions WHERE ' + criteria.where;
	var countStmt = prepare(countSql);
	var row = countStmt.get.apply(countStmt, criteria.params);
	return row.count;
}

function sqlGetRandom(type, diff, category, extra) {
	var count = sqlCount(type, diff, category, extra);
	if (!count) return null;
	var offset = Math.floor(Math.random() * count);
	var criteria = sqlCriteria(type, diff, category, extra);
	var sql = 'SELECT * FROM questions WHERE ' + criteria.where + ' LIMIT 1 OFFSET ?';
	var stmt = prepare(sql);
	return rowToQuestion(stmt.get.apply(stmt, criteria.params.concat([offset])));
}

function chooseWeightedCategory(distribution) {
	var total = 0;
	var cat;
	for (cat in distribution) total += Math.max(0, distribution[cat] || 0);
	if (!total) return '';
	var target = Math.random() * total;
	for (cat in distribution) {
		target -= Math.max(0, distribution[cat] || 0);
		if (target <= 0) return cat;
	}
	return '';
}

function getQuestion(type, diff, category, cb, extra) {
	extra = extra || {};
	var selectedCategory = category;
	if (category && typeof category === 'object') {
		selectedCategory = chooseWeightedCategory(category);
		if (!selectedCategory) {
			cb(null);
			return;
		}
	}
	if (useSqlite) {
		var found = sqlGetRandom(type, diff, selectedCategory, extra);
		if (!found && selectedCategory !== category) found = sqlGetRandom(type, diff, category, extra);
		cb(found);
		return;
	}
	var pool = memoryPoolFor(type, diff, selectedCategory, extra);
	if (!pool.length && selectedCategory !== category) pool = memoryPoolFor(type, diff, category, extra);
	if (!pool.length) {
		cb(null);
		return;
	}
	cb(copyQuestion(pool[Math.floor(Math.random() * pool.length)]));
}

function countQuestions(type, diff, category, cb, extra) {
	var total = 0;
	if (category && typeof category === 'object') {
		var categories = Object.keys(category).filter(function(cat) { return category[cat] > 0; });
		categories.forEach(function(cat) {
			total += useSqlite ? sqlCount(type, diff, cat, extra) : memoryPoolFor(type, diff, cat, extra).length;
		});
	} else {
		total = useSqlite ? sqlCount(type, diff, category, extra) : memoryPoolFor(type, diff, category, extra).length;
	}
	cb(total);
}

function sqlMetadata() {
	var subcategories = {};
	prepare("SELECT DISTINCT category, subcategory FROM questions WHERE subcategory != ''").all().forEach(function(row) {
		if (!subcategories[row.category]) subcategories[row.category] = {};
		subcategories[row.category][row.subcategory] = true;
	});
	var subcatObj = {};
	Object.keys(subcategories).forEach(function(cat) {
		subcatObj[cat] = Object.keys(subcategories[cat]).sort();
	});
	var years = prepare('SELECT MIN(NULLIF(year, 0)) AS min, MAX(year) AS max FROM questions').get();
	return {
		packet_difficulties: packetDifficultySort(values('packet_difficulty')),
		subcategories: subcatObj,
		years: { min: years.min || 0, max: years.max || 0 },
		tournaments: values('tournament').sort(),
		total_questions: prepare('SELECT COUNT(*) AS count FROM questions').get().count
	};
}

function memoryMetadata() {
	var years = [];
	var subcategories = {};
	var tournaments = {};
	questions.forEach(function(q) {
		if (q.year) years.push(q.year);
		if (!subcategories[q.category]) subcategories[q.category] = {};
		if (q.subcategory) subcategories[q.category][q.subcategory] = true;
		if (q.tournament) tournaments[q.tournament] = true;
	});
	var subcatObj = {};
	Object.keys(subcategories).forEach(function(cat) {
		subcatObj[cat] = Object.keys(subcategories[cat]).sort();
	});
	return {
		packet_difficulties: packetDifficultySort(memoryValues('packet_difficulty')),
		subcategories: subcatObj,
		years: {
			min: years.length ? Math.min.apply(Math, years) : 0,
			max: years.length ? Math.max.apply(Math, years) : 0
		},
		tournaments: Object.keys(tournaments).sort(),
		total_questions: questions.length
	};
}

function metadata() {
	return useSqlite ? sqlMetadata() : memoryMetadata();
}

function getCategories() {
	return ordered(values('category'), CATEGORY_ORDER);
}

function getDifficulties() {
	return ordered(values('difficulty'), DIFFICULTY_ORDER);
}

function getParameters(type, difficulty, cb) {
	cb(getDifficulties(), getCategories(), metadata());
}

function getTypes() { return ['qb']; }

function getById(id, cb) {
	if (useSqlite) {
		return cb(rowToQuestion(prepare('SELECT * FROM questions WHERE qid = ? LIMIT 1').get(String(id))));
	}
	for (var i = 0; i < questions.length; i++) {
		if (questions[i].qid === String(id)) return cb(copyQuestion(questions[i]));
	}
	cb(null);
}

function memoryFindIndexById(id) {
	id = String(id);
	for (var i = 0; i < questions.length; i++) {
		if (questions[i].qid === id) return i;
	}
	return -1;
}

function sanitizeChanges(changes) {
	var allowed = {};
	UPDATE_FIELDS.forEach(function(key) {
		if (Object.prototype.hasOwnProperty.call(changes || {}, key)) allowed[key] = changes[key];
	});
	return allowed;
}

function saveCorrection(qid, allowed) {
	try {
		fs.mkdirSync(dataDir(), { recursive: true });
		fs.appendFileSync(correctionsFile(), JSON.stringify({
			type: 'update', qid: qid, changes: allowed, date: new Date().toISOString()
		}) + '\n');
	} catch (err) {
		console.error('failed saving question correction', err);
	}
}

function applyCorrection(record) {
	if (!record || record.type !== 'update' || !record.qid) return;
	var allowed = sanitizeChanges(record.changes || {});
	if (!Object.keys(allowed).length) return;
	if (useSqlite) {
		var sets = [];
		var params = [];
		Object.keys(allowed).forEach(function(key) {
			sets.push(key + ' = ?');
			params.push(key === 'tags' ? JSON.stringify(allowed[key] || []) : allowed[key]);
		});
		params.push(String(record.qid));
		(function() {
			var updateSql = 'UPDATE questions SET ' + sets.join(', ') + ' WHERE qid = ?';
			var updateStmt = db.prepare(updateSql);
			updateStmt.run.apply(updateStmt, params);
		})();
		return;
	}
	var index = memoryFindIndexById(record.qid);
	if (index === -1) return;
	for (var key in allowed) questions[index][key] = allowed[key];
}

function applyCorrections() {
	var file = correctionsFile();
	if (!fs.existsSync(file)) return;
	try {
		fs.readFileSync(file, 'utf8').split(/\r?\n/).forEach(function(line) {
			if (!line.trim()) return;
			try { applyCorrection(JSON.parse(line)); } catch (err) {}
		});
	} catch (err) {
		console.error('failed applying question corrections', err);
	}
}

function updateQuestion(id, changes, cb) {
	var allowed = sanitizeChanges(changes);
	if (!Object.keys(allowed).length) {
		getById(id, cb);
		return;
	}
	if (useSqlite) {
		var existing = rowToQuestion(prepare('SELECT * FROM questions WHERE qid = ? LIMIT 1').get(String(id)));
		if (!existing) {
			if (cb) cb(null);
			return;
		}
		var sets = [];
		var params = [];
		Object.keys(allowed).forEach(function(key) {
			sets.push(key + ' = ?');
			params.push(key === 'tags' ? JSON.stringify(allowed[key] || []) : allowed[key]);
			existing[key] = allowed[key];
		});
		params.push(String(id));
		var sql = 'UPDATE questions SET ' + sets.join(', ') + ' WHERE qid = ?';
		(function() {
			var updateStmt = db.prepare(sql);
			updateStmt.run.apply(updateStmt, params);
		})();
		saveCorrection(id, allowed);
		if (cb) cb(existing);
		return;
	}
	var index = memoryFindIndexById(id);
	if (index === -1) {
		if (cb) cb(null);
		return;
	}
	for (var key in allowed) questions[index][key] = allowed[key];
	poolCache = {};
	saveCorrection(id, allowed);
	if (cb) cb(copyQuestion(questions[index]));
}

module.exports = {
	initialize_remote: initializeRemote,
	ready: ready,
	get_types: getTypes,
	get_question: getQuestion,
	get_by_id: getById,
	count_questions: countQuestions,
	get_categories: getCategories,
	get_difficulties: getDifficulties,
	get_parameters: getParameters,
	update_question: updateQuestion,
	metadata: metadata,
	normalizeQuestion: normalizeQuestion,
	_normalizeCategory: normalizeCategory,
	_normalizePacketDifficulty: normalizePacketDifficulty,
	_filterQuestions: memoryFilterQuestions
};
