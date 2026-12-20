# Answer-line cleanup shared by the server, offline importer, and checker tests.
# Packet answers arrive with decades of mutually inconsistent typography:
# HTML underline tags, Markdown bolding, editor sigils, pronunciation notes,
# score annotations, curly quotes, and accidental whitespace. The checker only
# understands Protobowl's curly-brace required-part markup, so normalize those
# representations here without deleting accept/prompt instructions.

clean_answer_line = (answer) ->
	text = (answer || '') + ''
	text = text
		.replace(/[“”„‟]/g, '"')
		.replace(/[‘’‚‛]/g, "'")
		.replace(/[‐‑‒–—―]/g, '-')
		.replace(/<\s*(u|strong|b)\s*>/ig, '{')
		.replace(/<\s*\/\s*(u|strong|b)\s*>/ig, '}')
		.replace(/<[^>]+>/g, '')
		.replace(/\*\*([^*]+)\*\*/g, '{$1}')
		.replace(/__([^_]+)__/g, '{$1}')
		.replace(/\[<\/?u>\]/g, '')
		.replace(/\s+/g, ' ')
		.trim()

	# Remove two-letter editor/packet sigils and trailing point-value notes;
	# retain bracketed accept/prompt instructions, which are semantically
	# important to the checker.
	text = text
		.replace(/<([A-Z][A-Z]|[A-Z][a-z][A-Z])>/g, '')
		.replace(/\[([A-Z][A-Z]|[A-Z][a-z][A-Z])\]/g, '')
		.replace(/\s*\(\{?\d{1,2}\}?\)\s*$/g, '')
		.trim()

	# Pronunciation guides are not alternate answers. They are conventionally
	# trailing parentheticals dominated by stressed syllables and hyphens, for
	# example "(HI-ah-LIE)" or "(prah-nouncedthus)". Only remove concise guides
	# which contain no directive words; parenthetical "or" alternatives remain.
	text = text.replace /\s*\(([^\(\)]{2,60})\)\s*$/, (match, inner) ->
		if /accept|prompt|or|equivalent|before|after|until/i.test(inner)
			return match
		if /^[A-Za-z][A-Za-z\-\s']*$/.test(inner) and inner.indexOf('-') isnt -1 and inner.length <= 45
			return ''
		match

	# Drop punctuation-free editor notes sometimes appended after the answer.
	text = text
		.replace(/\s*\[ed\.?[^\]]*\]$/i, '')
		.replace(/\s*\[note[^\]]*\]$/i, '')
		.replace(/\s+/g, ' ')
		.trim()

	# Unbalanced braces are worse than no required-part markup at all.
	opens = (text.match(/\{/g) || []).length
	closes = (text.match(/\}/g) || []).length
	if opens isnt closes
		text = text.replace(/\{|\}/g, '')

	text

if exports?
	exports.cleanAnswerLine = clean_answer_line
else if window?
	window.cleanAnswerLine = clean_answer_line
