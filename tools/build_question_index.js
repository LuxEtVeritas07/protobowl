'use strict';

var path = require('path');
process.chdir(path.join(__dirname, '..'));
require('../server/question_store').initialize_remote(function() {
	var store = require('../server/question_store');
	console.log('question index ready:', store.metadata().total_questions, 'questions');
});
