'use strict';

var assert = require('assert');
var checker = require('../shared/checker3');

function ruling(input, answer, question) {
	return checker.checkAnswerDetailed(input, answer, question || 'For 10 points, name this answer.');
}

var exactCases = [
	['Emily Dickinson', '{Emily Dickinson}'],
	['the seagull', 'The {Seagull} [or {Chayka}]'],
	['chayka', 'The {Seagull} [or {Chayka}]'],
	['DADT', "{Don't Ask, Don't Tell} [or {DADT}]"],
	['second', '2 [accept {two} or {second}]'],
	['IV', '4 [accept {four} or {fourth} or {IV}]'],
	['euler', 'Leonhard Euler'],
	['The Gilded Age A Tale of Today', 'The Gilded Age: A Tale of To-day'],
	['mathematics', '{math}ematics [or {arithmetic}]'],
	['irrigating', '{irrigation} [accept word forms like {irrigating} or {irrigate}]']
];

exactCases.forEach(function(pair) {
	assert.strictEqual(ruling(pair[0], pair[1]), true, pair[0] + ' should be accepted');
});

var typoCases = [
	['loenhard euler', 'Leonhard Euler'],
	['wsahington irving', 'Washington Irving'],
	['mtahematics', '{math}ematics [or {arithmetic}]'],
	['cnocerto for orchestra', '{Concerto for Orchestra}']
];

typoCases.forEach(function(pair) {
	assert.strictEqual(ruling(pair[0], pair[1]), true, pair[0] + ' typo should be accepted');
});

assert.strictEqual(ruling('concerto', '{Concerto for Orchestra} [prompt on {concerto}]'), 'prompt');
assert.strictEqual(ruling('4 2 5 3 1', '4 2 5 3 1'), true);
assert.strictEqual(ruling('1 2 3 4 5', '4 2 5 3 1'), false);
assert.strictEqual(ruling('4 5 2 3 1', '4 2 5 3 1'), false);

var rejectionCases = [
	['Henry Clay Frick', 'Henry {Clay} [reject "Henry Clay Frick"]'],
	['carboxyl', 'carbonyl'],
	['carbonyl', 'carboxyl'],
	['proton', 'photon'],
	['nitrite', 'nitrate'],
	['Napoleon', 'George Washington'],
	['completely unrelated wrong answer', '{irrigation} [accept word forms like {irrigating}]']
];

rejectionCases.forEach(function(pair) {
	assert.strictEqual(ruling(pair[0], pair[1]), false, pair[0] + ' should be rejected');
});

console.log('checker tests passed');
