/*
 * Shared question normalization and filtering helpers.
 * Plain ES5/UMD because this file is used by the server, the build tools,
 * and the browser bundle.
 */
(function (root, factory) {
	if (typeof module !== 'undefined' && module.exports) {
		module.exports = factory();
	} else {
		root.QuestionUtils = factory();
	}
}(this, function () {
	'use strict';

	function cleanWhitespace(text) {
		return String(text || '')
			.replace(/[\u2018\u2019]/g, "'")
			.replace(/[\u201c\u201d]/g, '"')
			.replace(/[\u2013\u2014]/g, '-')
			.replace(/\u00a0/g, ' ')
			.replace(/\s+/g, ' ')
			.trim();
	}

	function stripDiacritics(text) {
		text = String(text || '');
		if (typeof removeDiacritics !== 'undefined') {
			return removeDiacritics(text);
		}
		if (String.prototype.normalize) {
			return text.normalize('NFD').replace(/[\u0300-\u036f]/g, '');
		}
		return text;
	}

	function cleanQuestionText(text) {
		return cleanWhitespace(text)
			.replace(/\[\s*(?:read|reading|note to reader)[^\]]*\]/ig, ' ')
			.replace(/\s+/g, ' ')
			.trim();
	}

	function looksLikePronunciation(text) {
		if (!text) return false;
		if (/\b(?:accept|prompt|or|also|equivalent|like|before|after|until|do not)\b/i.test(text)) return false;
		if (/[A-Z]{2,}[-\s][a-z]/.test(text)) return true;
		if (/^[A-Za-z]+(?:-[A-Za-z]+)+$/.test(text) && /(?:^|-)[A-Z]{2,}(?:-|$)/.test(text)) return true;
		if (/\b(?:pronounced|pronunciation)\b/i.test(text)) return true;
		return /(?:^|[-\s])(?:ah|ay|ee|eh|eye|ih|oh|oo|ow|uh|y)(?:[-\s]|$)/i.test(text) && text.length < 60;
	}

	function cleanAnswerText(answer) {
		var cleaned = cleanWhitespace(answer)
			.replace(/<\/?(?:u|b|i|em|strong)>/ig, '')
			.replace(/\{[ \t]*\}/g, '')
			.replace(/\[[ \t]*\]/g, '');

		cleaned = cleaned.replace(/\(([^()]*)\)/g, function (whole, inner) {
			return looksLikePronunciation(inner) ? ' ' : whole;
		});

		return cleanWhitespace(cleaned)
			.replace(/\s+([\],;:)\}])/g, '$1')
			.replace(/([\[,(\{])\s+/g, '$1')
			.trim();
	}

	function canonicalAnswerKey(answer) {
		var key = stripDiacritics(cleanAnswerText(answer).toLowerCase());
		key = key
			.replace(/\b(?:accept|prompt(?: on)?|do not accept|or|before|after|until|equivalents?|word forms?)\b/g, ' ')
			.replace(/[\{\}\[\]\(\);,:"']/g, ' ')
			.replace(/\b(?:the|a|an)\b/g, ' ')
			.replace(/[^a-z0-9]+/g, ' ')
			.replace(/\s+/g, ' ')
			.trim();
		return key;
	}

	var CATEGORY_PATTERNS = [
		['Literature', /\b(?:literature|fiction|poetry|poem|novel|drama|playwright|literary|brit lit|american lit|world lit|sci-fi|science fiction)\b/i],
		['History', /\b(?:history|historical|archaeology|ancient|medieval|renaissance|civil war|world war|european history|american history|asian history|african history|revolution|battle|empire|dynasty|treaty|president|monarch)\b/i],
		['Social Science', /\b(?:social science|economics|psychology|sociology|anthropology|linguistics|political science|law|business)\b/i],
		['Science', /\b(?:science|biology|bio|chemistry|chem|physics|math|mathematics|computer science|astronomy|earth science|geology|medicine|engineering|technology|electron|cell|molecule|element|equation|planet|species|quantum)\b/i],
		['Fine Arts', /\b(?:fine arts|art|arts|painting|sculpture|architecture|music|opera|classical|composer|film|photography|visual arts|auditory arts)\b/i],
		['Mythology', /\b(?:mythology|myth|norse|greek myth|roman myth|legend|folklore)\b/i],
		['Philosophy', /\b(?:philosophy|philosopher|ethics|logic|metaphysics|epistemology)\b/i],
		['Religion', /\b(?:religion|religious|theology|bible|biblical|christianity|islam|judaism|hinduism|buddhism)\b/i],
		['Geography', /\b(?:geography|geographic|places|current events|government|politics|civics)\b/i],
		['Trash', /\b(?:trash|pop culture|popular culture|sports|television|tv|movies|video games|music culture)\b/i]
	];

	function canonicalCategory(category, subcategory) {
		var text = cleanWhitespace((subcategory || '') + ' ' + (category || ''));
		var i;
		if (!text) return '';
		for (i = 0; i < CATEGORY_PATTERNS.length; i++) {
			if (CATEGORY_PATTERNS[i][1].test(text)) return CATEGORY_PATTERNS[i][0];
		}
		text = cleanWhitespace(category || subcategory);
		for (i = 0; i < CATEGORY_PATTERNS.length; i++) {
			if (CATEGORY_PATTERNS[i][0].toLowerCase() === text.toLowerCase()) return CATEGORY_PATTERNS[i][0];
		}
		return text;
	}


	function inferCategory(text) {
		text = cleanWhitespace(text);
		for (var i = 0; i < CATEGORY_PATTERNS.length; i++) {
			if (CATEGORY_PATTERNS[i][1].test(text)) return CATEGORY_PATTERNS[i][0];
		}
		return '';
	}

	var DIFFICULTY_SPECS = [
		{ id: 'MS', rank: 1, pattern: /\b(?:ms|middle school|junior high|junior|elementary)\b/i },
		{ id: 'HS', rank: 2, pattern: /\b(?:hs|high school|nsc|hsnct|ssnct|novice)\b/i },
		{ id: 'College', rank: 3, pattern: /\b(?:college|collegiate|university|acf regionals|acf fall|penn bowl|regional)\b/i },
		{ id: 'College Nationals', rank: 4, pattern: /\b(?:acf nationals|nationals|national championship|ict|intercollegiate championship)\b/i },
		{ id: 'Open', rank: 5, pattern: /\b(?:open|masters|chicago open|co|hard|expert)\b/i }
	];

	function difficultySpec(value) {
		var text = cleanWhitespace(value);
		var i;
		if (!text) return null;
		for (i = DIFFICULTY_SPECS.length - 1; i >= 0; i--) {
			if (DIFFICULTY_SPECS[i].pattern.test(text)) return DIFFICULTY_SPECS[i];
		}
		for (i = 0; i < DIFFICULTY_SPECS.length; i++) {
			if (DIFFICULTY_SPECS[i].id.toLowerCase() === text.toLowerCase()) return DIFFICULTY_SPECS[i];
		}
		return null;
	}

	function inferDifficulty(difficulty, tournament, round) {
		var base = difficultySpec(difficulty);
		var packetText = cleanWhitespace((tournament || '') + ' ' + (round || ''));
		var inferred = difficultySpec(packetText);
		var nationals = difficultySpec('College Nationals').pattern.test(packetText);

		if (base && base.id === 'HS') return base;
		if (base && base.id === 'MS') return base;
		if (base && base.id === 'Open') return base;
		if (base && base.id === 'College') {
			if (nationals) return difficultySpec('College Nationals');
			return base;
		}
		if (inferred) return inferred;
		if (base) return base;
		return null;
	}

	function normalizeQuestion(raw) {
		raw = raw || {};
		var qid = raw.qid || raw.id || (raw._id && (raw._id.$oid || raw._id.toString())) || '';
		var category = cleanWhitespace(raw.category || '');
		var subcategory = cleanWhitespace(raw.subcategory || raw.subject || category);
		var spec = inferDifficulty(raw.difficulty, raw.tournament, raw.round);
		var difficulty = spec ? spec.id : cleanWhitespace(raw.difficulty || '');
		var canonical = canonicalCategory(category, subcategory);
		if (!canonical) canonical = inferCategory((raw.question || '') + ' ' + (raw.answer || ''));
		return {
			qid: qid,
			answer: cleanAnswerText(raw.answer || ''),
			category: canonical,
			subcategory: subcategory,
			difficulty: difficulty,
			difficulty_rank: spec ? spec.rank : 0,
			num: raw.num || null,
			question: cleanQuestionText(raw.question || raw.tossup || ''),
			round: cleanWhitespace(raw.round || ''),
			tournament: cleanWhitespace(raw.tournament || raw.packet || ''),
			type: cleanWhitespace(raw.type || 'qb'),
			year: parseInt(raw.year, 10) || null,
			next: raw.next || null,
			value: raw.value || null
		};
	}

	function categoryMatches(questionCategory, filterCategory) {
		var key;
		if (!filterCategory) return true;
		if (typeof filterCategory === 'object') {
			for (key in filterCategory) {
				if (filterCategory.hasOwnProperty(key) && filterCategory[key] > 0 && key === questionCategory) return true;
			}
			return false;
		}
		return questionCategory === filterCategory;
	}

	function numericYear(value) {
		var year = parseInt(value, 10);
		return isNaN(year) ? null : year;
	}

	function questionMatchesFilters(question, filters) {
		var qyear, qdiff, fdiff;
		filters = filters || {};
		question = question || {};
		if (filters.type && question.type !== filters.type) return false;
		if (!categoryMatches(question.category, filters.category)) return false;
		if (filters.difficulty) {
			qdiff = difficultySpec(question.difficulty);
			fdiff = difficultySpec(filters.difficulty);
			if (fdiff && qdiff) {
				if (filters.difficultyMode === 'max' && qdiff.rank > fdiff.rank) return false;
				else if (filters.difficultyMode === 'min' && qdiff.rank < fdiff.rank) return false;
				else if ((!filters.difficultyMode || filters.difficultyMode === 'exact') && qdiff.id !== fdiff.id) return false;
			} else if (question.difficulty !== filters.difficulty) {
				return false;
			}
		}
		qyear = numericYear(question.year);
		if (filters.yearMin && (!qyear || qyear < numericYear(filters.yearMin))) return false;
		if (filters.yearMax && (!qyear || qyear > numericYear(filters.yearMax))) return false;
		if (filters.tournament && String(question.tournament || '') !== String(filters.tournament)) return false;
		if (filters.round && String(question.round || '') !== String(filters.round)) return false;
		return true;
	}

	return {
		cleanWhitespace: cleanWhitespace,
		stripDiacritics: stripDiacritics,
		cleanQuestionText: cleanQuestionText,
		cleanAnswerText: cleanAnswerText,
		canonicalAnswerKey: canonicalAnswerKey,
		canonicalCategory: canonicalCategory,
		inferCategory: inferCategory,
		inferDifficulty: inferDifficulty,
		difficultySpec: difficultySpec,
		normalizeQuestion: normalizeQuestion,
		questionMatchesFilters: questionMatchesFilters,
		categoryPatterns: CATEGORY_PATTERNS,
		difficulties: DIFFICULTY_SPECS
	};
}));
