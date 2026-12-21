'use strict';

var assert = require('assert');
var io = require('socket.io-client');

var url = process.env.PROTOBOWL_TEST_URL || 'http://localhost:5566';
var roomName = 'runtime-' + Date.now().toString(36);
var socket = io(url, { 'force new connection': true });
var latest = {};
var joined = false;
var answered = false;
var finished = false;
var timer = setTimeout(function() {
	console.error('runtime protocol test timed out');
	process.exit(1);
}, 12000);

function finish(code) {
	clearTimeout(timer);
	try { socket.disconnect(); } catch (e) {}
	process.exit(code);
}

function answerCore(answer) {
	var bold = answer.match(/\{([^{}]+)\}/);
	var core = bold ? bold[1] : answer.replace(/\{|\}/g, '').replace(/\s*\[[\s\S]*$/, '');
	return core.replace(/\s+/g, ' ').trim();
}

socket.on('connect', function() {
	socket.emit('join', {
		cookie: 'runtime-cookie-' + Date.now(),
		room_name: roomName,
		question_type: 'qb',
		version: 8,
		agent: 'runtime-test'
	});
});

socket.on('joined', function() {
	joined = true;
	socket.emit('set_lock', false);
	socket.emit('set_packet_difficulty', 'Nationals');
	socket.emit('set_year_range', { min: 2024, max: 2026 });
	setTimeout(function() { socket.emit('next'); }, 250);
});

socket.on('sync', function(data) {
	Object.keys(data).forEach(function(key) { latest[key] = data[key]; });
	if (!answered && latest.qid && latest.question && typeof latest.answer === 'string') {
		assert.strictEqual(latest.answer, '', 'active answer must be redacted');
		assert(latest.info && latest.info.packet_difficulty === 'Nationals', 'expected Nationals metadata');
		assert(latest.info.year >= 2024 && latest.info.year <= 2026, 'expected modern year filter');
		answered = true;
		var db = new (require('node:sqlite').DatabaseSync)(__dirname + '/../data/questions.sqlite', { readOnly: true });
		var row = db.prepare('SELECT answer FROM questions WHERE qid = ?').get(latest.qid);
		db.close();
		assert(row && row.answer, 'qid should exist in SQLite store');
		var guess = answerCore(row.answer);
		socket.emit('buzz', latest.qid);
		setTimeout(function() {
			socket.emit('guess', { text: guess, done: true });
		}, 150);
	}
	if (answered && !finished && latest.users && latest.users[0] && Object.keys(latest.users[0].corrects || {}).length >= 1) {
		finished = true;
		assert(latest.question_metadata && latest.question_metadata.total_questions > 40000, 'expected metadata');
		console.log('server runtime tests passed');
		finish(0);
	}
});

socket.on('connect_error', function(err) {
	console.error(err && err.message || err);
	finish(1);
});

setTimeout(function() {
	if (!joined) {
		console.error('did not join room');
		finish(1);
	}
}, 3000);
