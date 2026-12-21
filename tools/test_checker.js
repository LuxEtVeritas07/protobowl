#!/usr/bin/env node
require('./node_modules/coffee-script');
const assert = require('assert');
const { checkAnswer } = require('../shared/checker2.coffee');
const taxonomy = require('../shared/taxonomy.coffee');
const fs = require('fs');
const path = require('path');

const cases = [
  ['The Gilded Age: A Tale of To-day', '{The Gilded Age: A Tale of To-day}', true],
  ['Gilded Age A Tale of Today', '{The Gilded Age: A Tale of To-day}', 'prompt'],
  ['UNESCO headquarters/building', '{UNESCO headquarters/building}', true],
  ['The Death of Wolfe', '{The Death of Wolfe} [or {Wolfe’s Death}]', true],
  ['“The Death of Wolfe”', '{The Death of Wolfe} [or {Wolfe’s Death}]', true],
  ['4 2 5 3 1', '{4 2 5 3 1}', true],
  ['1 2 3 4 5', '{4 2 5 3 1}', false],
  ['carboxyl', '{carbonyl}', false],
  ['physicians', '{doctor}s [or {physician}s]', true]
];

for (const [guess, answer, expected] of cases) {
  assert.strictEqual(checkAnswer(guess, answer, ''), expected, `${guess} vs ${answer}`);
}

assert(taxonomy.question_matches(
  { difficulty: 'HS', packet_difficulty: 'Regular High School', difficulty_number: 3, category: 'Science', subcategory: 'Biology', year: 2020 },
  'Regular High School', 'Biology', 2015, 2025
));
assert(taxonomy.question_matches(
  { difficulty: 'HS', difficulty_number: 3, category: 'Science', subcategory: 'Biology', year: 2020 },
  'HS', 'Science', 2015, 2025
));
assert(!taxonomy.question_matches(
  { difficulty: 'HS', difficulty_number: 3, category: 'Science', subcategory: 'Biology', year: 2020 },
  'College', 'Science', 2015, 2025
));

function stripDirectives(answer) {
  return String(answer)
    .replace(/\[[^\]]*\]/g, ' ')
    .replace(/\([^\)]*\)/g, ' ')
    .replace(/<[^>]+>/g, '')
    .replace(/[{}]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

let corpusChecked = 0;
const questionDir = path.join(__dirname, '..', 'client', 'static', 'questions');
for (const file of fs.readdirSync(questionDir).filter(name => /^qb-\d+\.js$/.test(name)).slice(0, 4)) {
  const text = fs.readFileSync(path.join(questionDir, file), 'utf8');
  const payload = JSON.parse(text.slice(text.indexOf('{"v"')).replace(/;\s*$/, ''));
  for (const row of payload.questions.slice(0, 25)) {
    const question = {};
    payload.fields.forEach((field, index) => { question[field] = row[index]; });
    const guess = stripDirectives(question.answer);
    if (!guess) continue;
    corpusChecked++;
    assert.strictEqual(checkAnswer(guess, question.answer, question.question), true, `corpus exact match failed for ${question.id}`);
  }
}
assert(corpusChecked >= 100, 'expected corpus regression coverage');

console.log('checker, taxonomy, and corpus regression tests passed');
