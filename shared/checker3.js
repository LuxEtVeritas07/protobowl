/*
 * Protobowl answer checker, third generation.
 *
 * The checker is deliberately conservative: answer-line directives are parsed
 * first, exact canonical matches win, prompt-on and do-not-accept directives
 * are honored, and fuzzy matching is only a fallback for small typographical
 * errors rather than a substitute for knowing the answer.
 */
(function(root, factory) {
	var api = factory();
	if (typeof module !== 'undefined' && module.exports) module.exports = api;
	if (root) root.checkAnswer = api.checkAnswer;
})(typeof window !== 'undefined' ? window : this, function() {
	'use strict';

	var STOPWORDS = {};
	('a an and any as at battle war by can de do for from have her him his in is it la le of on or she so that the this to was y lol derp merp haha')
		.split(' ').forEach(function(word) { STOPWORDS[word] = true; });

	var EQUIVALENT_GROUPS = [
		['zero', 'zeroth', '0'],
		['one', 'first', 'i', '1', '1st'],
		['two', 'second', 'ii', '2', '2nd'],
		['three', 'third', 'iii', '3', '3rd'],
		['four', 'fourth', 'iv', '4', '4th'],
		['five', 'fifth', 'v', '5', '5th'],
		['six', 'sixth', 'vi', '6', '6th'],
		['seven', 'seventh', 'vii', '7', '7th'],
		['eight', 'eighth', 'viii', '8', '8th'],
		['nine', 'ninth', 'ix', '9', '9th'],
		['ten', 'tenth', 'x', '10', '10th'],
		['eleven', 'eleventh', 'xi', '11', '11th'],
		['twelve', 'twelfth', 'xii', '12', '12th'],
		['thirteen', 'thirteenth', 'xiii', '13', '13th'],
		['fourteen', 'fourteenth', 'xiv', '14', '14th'],
		['fifteen', 'fifteenth', 'xv', '15', '15th'],
		['sixteen', 'sixteenth', 'xvi', '16', '16th'],
		['seventeen', 'seventeenth', 'xvii', '17', '17th'],
		['eighteen', 'eighteenth', 'xviii', '18', '18th'],
		['nineteen', 'nineteenth', 'xix', '19', '19th'],
		['twenty', 'twentieth', 'xx', '20', '20th'],
		['thirty', 'thirtieth', 'xxx', '30', '30th'],
		['hundred', 'hundredth', 'c', '100', '100th'],
		['pi', 'π'],
		['doctor', 'dr'],
		['mister', 'mr'],
		['saint', 'st'],
		['versus', 'vs'],
		['logarithm', 'log']
	];
	var EQUIVALENTS = {};
	var NUMERIC_EQUIVALENTS = {};
	EQUIVALENT_GROUPS.forEach(function(group) {
		group.forEach(function(item) {
			EQUIVALENTS[item] = group;
			NUMERIC_EQUIVALENTS[item] = group;
		});
	});

	var NICKNAME_GROUPS = [
		['albert', 'al'], ['robert', 'bob', 'rob'], ['william', 'will', 'bill', 'billy'],
		['richard', 'rich', 'dick'], ['james', 'jim', 'jimmy'], ['gregory', 'greg'],
		['christopher', 'chris'], ['benjamin', 'ben'], ['nicholas', 'nick'],
		['anthony', 'tony'], ['lawrence', 'larry'], ['edward', 'ed', 'edvard'],
		['samuel', 'sam'], ['vladimir', 'vlad'], ['michael', 'mike'],
		['elizabeth', 'lizzie', 'liz', 'beth'], ['margaret', 'maggie', 'peggy'],
		['katherine', 'kate', 'catherine', 'katie'], ['joseph', 'joe'],
		['thomas', 'tom'], ['daniel', 'dan', 'danny'], ['matthew', 'matt']
	];
	NICKNAME_GROUPS.forEach(function(group) {
		group.forEach(function(item) {
			if (!EQUIVALENTS[item]) EQUIVALENTS[item] = group;
		});
	});

	function removeDiacritics(text) {
		try {
			return String(text).normalize('NFKD').replace(/[\u0300-\u036f]/g, '');
		} catch (err) {
			return String(text);
		}
	}

	function normalizeUnicode(text) {
		text = removeDiacritics(String(text || ''));
		var replacements = [
			[/[“”«»„]/g, '"'], [/['’‘`]/g, ''],
			[/[‐‑‒–—−]/g, '-'], [/π/g, ' pi '],
			[/[×✕]/g, ' times '], [/÷/g, ' divided by '],
			[/[Ⅰ]/g, ' one '], [/²/g, ' squared '], [/³/g, ' cubed '],
			[/&/g, ' and '], [/\+/g, ' plus '], [/%/g, ' percent ']
		];
		for (var i = 0; i < replacements.length; i++) text = text.replace(replacements[i][0], replacements[i][1]);
		return text;
	}

	function canonical(text) {
		return normalizeUnicode(text)
			.toLowerCase()
			.replace(/\bno\.\s*/g, 'number ')
			.replace(/[^a-z0-9]+/g, ' ')
			.replace(/\s+/g, ' ')
			.trim();
	}

	function tokens(text) {
		var value = canonical(text);
		return value ? value.split(' ') : [];
	}

	function joined(list) {
		return list.join(' ').replace(/\s+/g, ' ').trim();
	}

	function withoutLeadingArticle(list) {
		var copy = list.slice();
		while (copy.length && (copy[0] === 'the' || copy[0] === 'an' || (copy[0] === 'a' && !(copy[1] && copy[1].length === 1)))) copy.shift();
		return copy;
	}

	function levenshtein(a, b) {
		if (a === b) return 0;
		var alen = a.length, blen = b.length;
		if (!alen) return blen;
		if (!blen) return alen;
		var previous = new Array(blen + 1);
		var beforePrevious = new Array(blen + 1);
		var i, j, cost;
		for (j = 0; j <= blen; j++) previous[j] = j;
		for (i = 1; i <= alen; i++) {
			var current = new Array(blen + 1);
			current[0] = i;
			for (j = 1; j <= blen; j++) {
				cost = a.charAt(i - 1) === b.charAt(j - 1) ? 0 : 1;
				current[j] = Math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost);
				if (i > 1 && j > 1 && a.charAt(i - 1) === b.charAt(j - 2) && a.charAt(i - 2) === b.charAt(j - 1)) {
					current[j] = Math.min(current[j], beforePrevious[j - 2] + 1);
				}
			}
			beforePrevious = previous;
			previous = current;
		}
		return previous[blen];
	}

	function consonants(word) {
		return String(word || '').replace(/[aeiouy]/g, '');
	}

	function simpleStem(word) {
		if (word.length > 5) {
			return word
				.replace(/(ization|isation)$/, 'ize')
				.replace(/(ational)$/, 'ate')
				.replace(/(iveness|fulness|ousness)$/, '')
				.replace(/(ment|ness|ity|ism|ist|ic|al|er|or|ion|tion|sion|ed|ing|es|s)$/, '');
		}
		return word.replace(/(es|s)$/, '');
	}

	function equivalent(a, b) {
		if (a === b) return true;
		var group = EQUIVALENTS[a];
		if (group && group.indexOf(b) !== -1) return true;
		group = EQUIVALENTS[b];
		if (group && group.indexOf(a) !== -1) return true;
		return simpleStem(a) === simpleStem(b);
	}

	var CONFUSABLE_PAIRS = {};
	[
		['carbonyl', 'carboxyl'],
		['proton', 'photon'],
		['neutron', 'neutrino'],
		['nitrate', 'nitrite'],
		['sulfate', 'sulfite'],
		['phosphate', 'phosphite']
	].forEach(function(pair) {
		CONFUSABLE_PAIRS[pair[0] + '\0' + pair[1]] = true;
		CONFUSABLE_PAIRS[pair[1] + '\0' + pair[0]] = true;
	});

	function confusable(a, b) {
		return !!CONFUSABLE_PAIRS[a + '\0' + b];
	}

	function fuzzyToken(a, b) {
		if (equivalent(a, b)) return true;
		if (confusable(a, b)) return false;
		if (!a || !b) return false;
		if (a.charAt(0) !== b.charAt(0)) return false;
		var minLength = Math.min(a.length, b.length);
		var maxLength = Math.max(a.length, b.length);
		if (minLength < 4) return false;
		if (maxLength - minLength > 1) return false;
		var distance = levenshtein(a, b);
		if (minLength <= 5) return distance <= 1 && a.slice(-1) === b.slice(-1);
		if (distance <= 1) return true;
		// Two-edit spelling mistakes are acceptable only when the consonant
		// skeleton is essentially intact. This catches ordinary transpositions
		// without collapsing chemically/semantically distinct near-neighbors.
		var skeletonDistance = levenshtein(consonants(a), consonants(b));
		if (minLength >= 6 && distance <= 2 && skeletonDistance <= 1) return true;
		if (minLength >= 6 && distance <= 3 && skeletonDistance === 0) return true;
		if (minLength >= 5 && (a.indexOf(b) === 0 || b.indexOf(a) === 0)) return true;
		return false;
	}

	function numericToken(token) {
		return /^[0-9]+$/.test(token) || !!NUMERIC_EQUIVALENTS[token];
	}

	function orderedNumericSeries(list) {
		if (list.length < 2) return false;
		for (var i = 0; i < list.length; i++) {
			if (!numericToken(list[i])) return false;
		}
		return true;
	}

	function stripFormatting(text) {
		return String(text || '')
			.replace(/<\/?(?:u|b|strong|em|i)>/ig, '')
			.replace(/\{\{|\}\}/g, '')
			.trim();
	}

	function contentTokens(text) {
		return tokens(stripFormatting(text).replace(/[{}]/g, ''));
	}

	function splitDirectiveSegments(answer) {
		var segments = [];
		var re = /\[([^\]]+)\]|\(([^()]+)\)/g;
		var match;
		while ((match = re.exec(answer))) segments.push(match[1] || match[2] || '');
		return segments;
	}

	function removeDirectiveSegments(text) {
		return String(text || '').replace(/\[[^\]]+\]|\([^()]+\)/g, ' ');
	}

	function splitAlternatives(text) {
		return String(text || '')
			.split(/\s+or\s+|\s*;\s*|\s*,\s*(?=accept|prompt|do not)|\s+and\s+(?=accept|prompt)/i)
			.map(function(item) { return item.trim(); })
			.filter(Boolean);
	}

	function cleanVariantText(text) {
		return cleanWhitespace(removeDirectiveSegments(stripFormatting(text)));
	}

	function cleanWhitespace(text) {
		return String(text || '').replace(/\s+/g, ' ').trim();
	}

	function boldTokens(text) {
		var found = [];
		var re = /\{([^{}]+)\}/g;
		var match;
		while ((match = re.exec(text))) {
			found = found.concat(contentTokens(match[1]));
		}
		return found;
	}

	function unique(list) {
		var seen = {};
		return list.filter(function(item) {
			var key = item.kind + ':' + item.text;
			if (!item.text || seen[key]) return false;
			seen[key] = true;
			return true;
		});
	}

	function makeVariant(text, kind, forceAllTokens) {
		var cleaned = cleanVariantText(text);
		var required = boldTokens(text);
		var all = contentTokens(cleaned);
		if (!required.length || forceAllTokens) required = all.slice();
		required = withoutLeadingArticle(required);
		var dedupedRequired = [];
		for (var ri = 0; ri < required.length; ri++) {
			var duplicate = false;
			for (var rj = 0; rj < dedupedRequired.length; rj++) {
				if (equivalent(required[ri], dedupedRequired[rj])) duplicate = true;
			}
			if (!duplicate) dedupedRequired.push(required[ri]);
		}
		required = dedupedRequired;
		return {
			text: cleaned,
			kind: kind || 'accept',
			required: required,
			all: withoutLeadingArticle(all),
			concat: all.join(''),
			requiredConcat: required.join('')
		};
	}

	function capitalizedWords(text) {
		var words = stripFormatting(text).replace(/[{}[\](),.;:]/g, ' ').split(/\s+/).filter(Boolean);
		return words.filter(function(word) {
			return /^[A-Z][a-z]/.test(word);
		});
	}

	function personLike(text) {
		var lower = canonical(text);
		if (/\b(war|battle|city|state|republic|kingdom|empire|company|university|mount|lake|river|theory|effect|disease|novel|symphony|house|act|treaty|square|park|avenue|street|bridge|island|club|party|school|museum|memorial)\b/.test(lower)) return false;
		var caps = capitalizedWords(text);
		return caps.length >= 2;
	}

	function primaryPortion(answerline) {
		var cut = answerline.length;
		var square = answerline.indexOf('[');
		var semicolon = answerline.indexOf(';');
		if (square !== -1) cut = Math.min(cut, square);
		if (semicolon !== -1) cut = Math.min(cut, semicolon);
		var directive = /\((?=\s*(?:accept|prompt|do\s+not|don'?t|both|either|or\b))/i.exec(answerline);
		if (directive) cut = Math.min(cut, directive.index);
		return answerline.slice(0, cut);
	}

	function parseAnswerline(answerline) {
		answerline = cleanWhitespace(answerline);
		var primary = primaryPortion(answerline);
		var variants = [makeVariant(primary, 'accept')];
		var slashWord = /\b([A-Za-z]+)\/([A-Za-z]+)\b/.exec(primary);
		if (slashWord) {
			variants.push(makeVariant(primary.replace(/\b[A-Za-z]+\/[A-Za-z]+\b/, slashWord[1]), 'accept'));
			variants.push(makeVariant(primary.replace(/\b[A-Za-z]+\/[A-Za-z]+\b/, slashWord[2]), 'accept'));
		}
		var prompts = [];
		var negatives = [];
		var notes = [];
		var segments = splitDirectiveSegments(answerline);
		var fullTextTokens = contentTokens(answerline);
		var eitherNames = /either\s+or\s+both|either\s+(?:of\s+)?(?:the\s+)?(?:two\s+)?names/i.test(answerline);
		var bothRequired = /both\s+(?:underlined\s+)?(?:parts|names|words)(?:\s+are)?\s+required/i.test(answerline);

		segments.forEach(function(segment) {
			notes.push(segment);
			var cleanedSegment = cleanWhitespace(segment);
			splitAlternatives(cleanedSegment).forEach(function(rawPart) {
				var part = cleanWhitespace(rawPart);
				if (!part) return;
				if (/^(?:both\s+(?:underlined\s+)?(?:parts|names|words)|either\s+or\s+both|equivalents?|word\s+forms?|descriptions?|descriptive\s+answers?)/i.test(part)) return;

				var negative = /^(?:(?:do\s+not|don'?t)\s+(?:accept|prompt(?:\s+on)?)|reject\s*)/i.test(part);
				var prompt = /^(?:prompt\s+on|prompt)/i.test(part);
				var accept = /^(?:accept|or)\b/i.test(part);

				part = part
					.replace(/^(?:(?:do\s+not|don'?t)\s+(?:accept|prompt(?:\s+on)?)|reject)\s*/i, '')
					.replace(/^(?:prompt\s+on|prompt|accept|or)\s*/i, '')
					.replace(/^(?:like|such\s+as)\s+/i, '')
					.replace(/[“”"']/g, '')
					.replace(/\s+(?:before|after|until|while|when|if|because|since|during)\b.*$/i, '')
					.replace(/\s+(?:at\s+any\s+time|at\s+this\s+point|alone)\s*$/i, '')
					.replace(/\s*,\s*(?:which|because|since|as\s+in)\b.*$/i, '')
					.trim();

				// A single accept clause may contain several alternatives.
				var pieces = accept ? part.split(/\s*(?:,|\bor\b)\s*/i) : [part];
				pieces.forEach(function(piece) {
					piece = cleanWhitespace(piece.replace(/^(?:accept|or)\s+/i, ''));
					if (!piece || /^(?:equivalents?|word\s+forms?)/i.test(piece)) return;
					var variant = makeVariant(piece, negative ? 'reject' : prompt ? 'prompt' : 'accept');
					if (!variant.all.length) return;
					if (negative) negatives.push(variant);
					else if (prompt) prompts.push(variant);
					else variants.push(variant);
				});
			});
		});

		if (!bothRequired && personLike(primary)) {
			var caps = capitalizedWords(primary);
			if (caps.length >= 2) {
				// Short names normally accept the final surname. Very long styled
				// names (for example, Hernan Cortes de Monroy y Pizarro) usually
				// foreground the first two capitalized words, so use the second.
				var surname = caps.length === 3 ? caps[2] : caps[1];
				variants.push(makeVariant(surname, 'accept', true));
				if (/^[A-Z][A-Za-z]+-[A-Z][A-Za-z]+\s+[A-Z]/.test(primary)) {
					var compressed = primary.replace(/^\s*([A-Z][A-Za-z]+)-[A-Z][A-Za-z]+/, '$1');
					variants.push(makeVariant(compressed, 'accept'));
				}
			}
		} else if (eitherNames && personLike(primary)) {
			var nameCaps = capitalizedWords(primary);
			if (nameCaps.length >= 2) {
				variants.push(makeVariant(nameCaps[0], 'accept', true));
				variants.push(makeVariant(nameCaps[nameCaps.length - 1], 'accept', true));
			}
		}

		return {
			raw: answerline,
			primary: makeVariant(primary, 'accept'),
			variants: unique(variants),
			prompts: unique(prompts),
			negatives: unique(negatives),
			noteTokens: withoutLeadingArticle(contentTokens(notes.join(' '))),
			allTokens: withoutLeadingArticle(fullTextTokens),
			orderedNumeric: orderedNumericSeries(withoutLeadingArticle(contentTokens(primary))) && !/[\/.,]/.test(primary),
			bothRequired: bothRequired
		};
	}

	function tokenIn(token, list, fuzzy) {
		for (var i = 0; i < list.length; i++) {
			if (equivalent(token, list[i])) return true;
			if (fuzzy && fuzzyToken(token, list[i])) return true;
		}
		return false;
	}

	function countMatches(required, input) {
		var count = 0;
		for (var i = 0; i < required.length; i++) {
			if (tokenIn(required[i], input, true)) count++;
		}
		return count;
	}

	function exactVariantMatch(input, variant) {
		var inputJoined = joined(input);
		var primaryJoined = joined(variant.all);
		var requiredJoined = joined(variant.required);
		if (variant.kind === 'reject') {
			return inputJoined === primaryJoined || input.join('') === variant.concat;
		}
		return inputJoined === primaryJoined || inputJoined === requiredJoined ||
			input.join('') === variant.concat || input.join('') === variant.requiredConcat;
	}

	function fuzzyConcatMatch(input, target) {
		var value = input.join('');
		if (!value || !target || value === target) return false;
		if (value.charAt(0) !== target.charAt(0)) return false;
		if (confusable(value, target)) return false;
		var minLength = Math.min(value.length, target.length);
		if (minLength < 5 || Math.abs(value.length - target.length) > 1) return false;
		var distance = levenshtein(value, target);
		if (distance <= 1) return true;
		return minLength >= 7 && distance <= 2 && levenshtein(consonants(value), consonants(target)) === 0;
	}

	function evaluateVariant(input, variant, answerData, questionTokens) {
		if (!variant.required.length) return { score: 0, missing: 1, extra: input.length };
		if (exactVariantMatch(input, variant) || fuzzyConcatMatch(input, variant.all.join(''))) {
			return { exact: true, score: 100, missing: 0, extra: 0 };
		}

		var matchedRequired = 0;
		var consumed = {};
		var i, j;
		for (i = 0; i < variant.required.length; i++) {
			var token = variant.required[i];
			var found = -1;
			for (j = 0; j < input.length; j++) {
				if (consumed[j]) continue;
				if (equivalent(token, input[j])) {
					found = j;
					break;
				}
			}
			if (found === -1) {
				for (j = 0; j < input.length; j++) {
					if (consumed[j]) continue;
					if (fuzzyToken(token, input[j])) {
						found = j;
						break;
					}
				}
			}
			if (found !== -1) {
				consumed[found] = true;
				matchedRequired++;
			}
		}

		var extra = [];
		for (j = 0; j < input.length; j++) {
			if (consumed[j]) continue;
			var word = input[j];
			if (STOPWORDS[word]) continue;
			if (tokenIn(word, variant.all, true)) continue;
			if (tokenIn(word, answerData.noteTokens, false)) continue;
			if (tokenIn(word, questionTokens, false) && questionTokens.length) continue;
			extra.push(word);
		}

		var missing = variant.required.length - matchedRequired;
		var coverage = matchedRequired / variant.required.length;
		var score = coverage * 70 + (matchedRequired ? 15 : 0) - missing * 8 - extra.length * 9;
		// Concatenated-input matching helps answers typed without spaces, but a
		// one-token surname embedded in a longer response must not receive enough
		// of a bonus to outrank a fuller variant with fewer extra words.
		if (variant.requiredConcat.length > 4 && input.join('').indexOf(variant.requiredConcat) !== -1) {
			if (variant.required.length > 1 || input.length === variant.required.length) score += 8;
		}
		return { score: score, missing: missing, extra: extra.length, coverage: coverage, matched: matchedRequired };
	}

	function bestEvaluation(input, variants, answerData, questionTokens) {
		var best = null;
		for (var i = 0; i < variants.length; i++) {
			var result = evaluateVariant(input, variants[i], answerData, questionTokens);
			result.variant = variants[i];
			if (!best || result.score > best.score) best = result;
		}
		return best;
	}

	function canonicalInput(compare) {
		return withoutLeadingArticle(tokens(compare));
	}

	function checkAnswer(compare, answer, question, config) {
		config = config || {};
		if (!compare || !answer) return false;
		var input = canonicalInput(compare);
		if (!input.length) return false;
		var answerData = parseAnswerline(answer);
		var questionTokens = contentTokens(question || '');

		// Ordered number/choice series are positional. In particular, a permutation
		// of "4 2 5 3 1" is not the same answer.
		if (answerData.orderedNumeric) {
			var expected = answerData.primary.required;
			if (input.length === expected.length) {
				var exactOrdered = true;
				for (var n = 0; n < input.length; n++) {
					if (!equivalent(input[n], expected[n])) exactOrdered = false;
				}
				return exactOrdered;
			}
			return false;
		}

		var negative = bestEvaluation(input, answerData.negatives, answerData, []);
		if (negative && negative.exact) return false;

		var accepted = bestEvaluation(input, answerData.variants, answerData, questionTokens);
		if (!accepted) return false;

		if (accepted.exact) return true;
		if (!accepted.missing && accepted.extra === 0) return true;

		var prompted = bestEvaluation(input, answerData.prompts, answerData, questionTokens);
		if (prompted && (prompted.exact || (!prompted.missing && prompted.extra === 0))) return 'prompt';

		// Near-complete answers are prompts, not failures; very sparse or noisy
		// answers remain incorrect.
		if (accepted.missing === 1 && accepted.coverage >= 0.5 && accepted.extra === 0) return 'prompt';
		if (accepted.coverage >= 0.65 && accepted.extra === 0) return 'prompt';

		return false;
	}

	function safeCheckAnswer(compare, answer, question, config) {
		try {
			return checkAnswer(compare, answer, question, config);
		} catch (err) {
			return false;
		}
	}

	return {
		checkAnswer: safeCheckAnswer,
		checkAnswerDetailed: checkAnswer,
		parseAnswerline: parseAnswerline,
		canonical: canonical,
		normalizeUnicode: normalizeUnicode,
		_levenshtein: levenshtein,
		_tokens: tokens
	};
});
