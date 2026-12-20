#!/usr/bin/env node
const path = require('path');
const fs = require('fs');
const os = require('os');
const root = path.resolve(__dirname, '..');
require(path.join(root, 'tools/node_modules/coffee-script'));

const remote = require(path.join(root, 'server/local'));
const corpus = path.join(root, 'data/questions.jsonl.gz');
process.env.PROTOBOWL_QUESTIONS = corpus;
process.env.PROTOBOWL_ROOM_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'protobowl-rooms-'));

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

remote.initialize_remote(() => {
  remote.get_year_bounds('qb', (min, max) => {
    assert(min === 2006 && max === 2011, `unexpected year bounds ${min}-${max}`);
  });
  const packetDiffs = remote.get_packet_difficulties('qb');
  for (const expected of ['Novice', 'Regular', 'Hard', 'Expert']) {
    assert(packetDiffs.includes(expected), `missing packet difficulty ${expected}`);
  }
  remote.get_question('qb', 'HS', 'Science', (question) => {
    assert(question, 'no HS Science question returned');
    assert(question.difficulty === 'HS', `wrong difficulty ${question.difficulty}`);
    assert(question.category === 'Science', `wrong category ${question.category}`);
    remote.get_question('qb', '', '', (filtered) => {
      assert(filtered, 'no year-filtered question returned');
      const year = parseInt(filtered.year, 10);
      assert(year >= 2009 && year <= 2010, `wrong year ${filtered.year}`);
      assert(filtered.packet_difficulty === 'Hard', `wrong packet difficulty ${filtered.packet_difficulty}`);
      const archivedState = {
        name: 'smoke-room',
        users: [],
        difficulty: 'HS',
        packet_difficulty: 'Hard',
        min_year: 2009,
        max_year: 2010
      };
      const room = { name: 'smoke-room', serialize: () => archivedState };
      remote.archiveRoom(room, () => {
        remote.loadRoom('smoke-room', (restored) => {
          assert(restored, 'room archive did not reload');
          assert(restored.packet_difficulty === 'Hard', 'archive lost packet difficulty');
          assert(restored.min_year === 2009 && restored.max_year === 2010, 'archive lost year range');
          remote.listArchived((list) => {
            assert(list.length === 1, 'archive listing missing room');
            console.log('local smoke test passed');
          });
        });
      });
    }, { min_year: 2009, max_year: 2010, packet_difficulty: 'Hard' });
  });
});
