'use strict';

var assert = require('assert');
var store = require('../server/question_store');

store.initialize_remote(function() {
	var meta = store.metadata();
	assert(meta.total_questions > 40000, 'expected full question corpus');
	assert(meta.years.max >= 2026, 'expected modern packet years');
	assert(meta.packet_difficulties.indexOf('Nationals') !== -1, 'expected packet difficulties');
	assert(meta.subcategories.Science && meta.subcategories.Science.length > 5, 'expected detailed science subcategories');

	store.count_questions('qb', 'HS', 'Science', function(count) {
		assert(count > 1000, 'expected many HS science questions');
		store.get_question('qb', 'HS', 'Science', function(question) {
			assert(question && question.question && question.answer, 'expected a question');
			assert.strictEqual(question.difficulty, 'HS');
			assert.strictEqual(question.category, 'Science');
			store.get_question('qb', 'HS', '', function(filtered) {
				assert(filtered, 'expected a filtered modern question');
				assert.strictEqual(filtered.packet_difficulty, 'Nationals');
				assert(filtered.year === 0 || filtered.year >= 2024, 'expected year filter to be respected');
				console.log('question store tests passed');
			}, { packet_difficulty: 'Nationals', year_min: 2024, year_max: 2026 });
		});
	});
});
