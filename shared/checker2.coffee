tokenize_line = (answer) ->
	if answer.split(' ').length is 1 and answer.indexOf('{') is -1 and answer.indexOf('}') is -1
		answer = '{' + answer + '}'

	tokens = answer
		.replace(/([\{\}\[\]\;\-\:\,\&\(\)\/])/g, " $1 ") # wrap all the special delimiting symbols		
		.replace(/['"‘’“”`]/g, '') # apostrophes and quotes are useless
		.replace(/\./g, ' ') # remove periods because they're kind of useless
		.replace(/\ +/g, ' ') # condense multiple spaces
		.trim() # removing leading and trailing spaces
		.split(' ') # split things up
	
	bold = false


	processed = []
	for token in tokens # loop to annotate each token with boldness state
		# console.log token
		if token is '{'
			bold = true
		else if token is '}'
			bold = false
		else if token not in ['-', ':', '=', '&', '%', '/']
			processed.push [bold, token]
	
	# console.log processed

	buffer = []
	completed = []
	for [bold, token] in processed # loop to split different statements
		if token.toLowerCase().trim() in ['[', 'or', ';', ']', '(', ')', ',', 'and', 'but']
			completed.push buffer if buffer.length
			buffer = []
		else
			buffer.push [bold, token]
	completed.push buffer if buffer.length # add the remainder
	
	# console.log completed

	# parse statements in reverse order for situations like accept either
	parsed = for group in completed.reverse()
		prefix_words = ["do","not","accept","or","prompt", "on", "just", "don't", "either", "i", "guess"]
		# ,"on", "either", "underlined", "portion", "equivalents", "equivalent", "word", "forms", "like", "any", "other", "in", "order"
		suffix_words = ["is", "read", "stated", "mentioned", "at", "any", "time"]
		splitters = ["before", "after", "during", "while", "until", "but"]
		prefix = []
		for [bold, token] in group # find all the words which belong as a prefix
			if token in prefix_words # maybe in the future, ignore bolded words
				prefix.push token
			else
				break
		# find the suffix
		suffix = []
		for i in [group.length...0]
			[bold, token] = group[i - 1]
			if prefix.length > 0 and token in suffix_words
				suffix.push token
			else
				break
		suffix.reverse()

		front = [] 
		back = []
		preposition = null
		for [bold, token] in group # split the acceptable responses by a preposition
			if preposition
				back.push [bold, token]
			else if token in splitters and bold is false
				preposition = token
			else if token in prefix or token in suffix
				0 #noop
			else
				front.push [bold, token]

		# console.log [prefix, front, preposition, back, suffix]
		[prefix, front, preposition, back, suffix]

	# Answer lines often say "do not accept or prompt on X". Naively
	# splitting at "or" leaves an empty negative clause followed (in reverse
	# parse order) by what looks like an ordinary prompt clause. Reattach the
	# negation so the matcher can enforce the writer's explicit instruction.
	for group, index in parsed
		[prefix, front, preposition, back, suffix] = group
		if 'not' in prefix and 'accept' in prefix and front.length is 0 and index > 0
			target = parsed[index - 1]
			target[0] = ['not'].concat(target[0]) unless 'not' in target[0]

	parsed

equivalence_map = do ->
	list = [
		['zero', 'zeroeth', 'zeroth', '0'],
		['one', 'first', 'i', '1', '1st'],
		['two', 'second', 'ii', '2', '2nd'],
		['three', 'third', 'iii', 'turd', '3', '3rd'],
		['four', 'forth', 'fourth', 'iv', '4', '4th'],
		['fifth', 'five', '5', '5th', 'v', 'versus', 'vs', 'against'],
		['sixth', 'six', 'vi', 'emacs', '6', '6th'],
		['seventh', 'seven', 'vii', '7', '7th'],
		['eight', 'eighth', '8', 'viii', 'iix', '8th'],
		['nine', 'nein', 'ninth', 'ix', '9', '9th'],
		['ten', 'tenth', '10', '10th', 'x', 'by', 'times', 'product', 'multiplied', 'multiply'],
		['eleventh', 'eleven', 'xi', '11th'],
		['twelfth', 'twelveth', 'twelve', '12', 'xii', '12th'],
		['thirteenth', 'thirteen', '13', 'xiii', '13th'],
		['fourteenth', 'fourteen', 'ixv', '14th'],
		['fifteenth', 'fifteen', '15', 'xv', '15th'],
		['sixteenth', 'sixteen', '16', 'xvi', '16th'],
		['seventeenth', 'seventeen', '17', 'xvii', '17th'],
		['eighteenth', 'eighteen', 'eightteen', '18', 'xviii', '18th'],
		['nineteenth', 'ninteenth', 'ninteen', 'nineteen', '19', 'ixx', '19th'],
		['twentieth', 'twenty', 'xx', '20', '20th'],
		['thirtieth', 'thirty', 'xxx', '30', '30th'],
		['hundred', 'c', '100', '100th'],
		['dr', 'doctor', 'drive'],
		['mr', 'mister']
		['ms', 'miss', 'mrs']
		['st', 'saint', 'street']
		['rd', 'road']
		['albert', 'al']
		['robert', 'bob', 'rob'],
		['william', 'will', 'bill'],
		['richard', 'rich', 'dick'],
		['jim', 'james']
		['gregory', 'greg'],
		['christopher', 'chris'],
		['benjamin', 'ben'],
		['nicholas', 'nick'],
		['anthony', 'tony'],
		['lawrence', 'larry'],
		['edward', 'edvard', 'edouard', 'ed']
		['kim', 'kimball']
		['vladimir', 'vlad']
		['samuel', 'samantha', 'sam']
		['log', 'logarithm']
		['constant', 'number']
	]
	map = {}
	for group in list
		for item in group
			console.warn("ITEM ALREADY EXISTS", item) if item of map
			map[item] = group
	return map
	

number_words =
	zero: 0, one: 1, first: 1, two: 2, second: 2, three: 3, third: 3,
	four: 4, fourth: 4, five: 5, fifth: 5, six: 6, sixth: 6,
	seven: 7, seventh: 7, eight: 8, eighth: 8, nine: 9, ninth: 9,
	ten: 10, tenth: 10, eleven: 11, eleventh: 11, twelve: 12, twelfth: 12,
	thirteen: 13, thirteenth: 13, fourteen: 14, fourteenth: 14,
	fifteen: 15, fifteenth: 15, sixteen: 16, sixteenth: 16,
	seventeen: 17, seventeenth: 17, eighteen: 18, eighteenth: 18,
	nineteen: 19, nineteenth: 19, twenty: 20, twentieth: 20,
	thirty: 30, thirtieth: 30, forty: 40, fortieth: 40, fifty: 50, fiftieth: 50,
	sixty: 60, sixtieth: 60, seventy: 70, seventieth: 70,
	eighty: 80, eightieth: 80, ninety: 90, ninetieth: 90

parse_number_text = (text) ->
	return null unless text
	normalized = text.toLowerCase()
		.replace(/(\d+)(st|nd|rd|th)\b/g, '$1')
		.replace(/-/g, ' ')
		.replace(/[^a-z0-9 ]/g, ' ')
		.replace(/\s+/g, ' ')
		.trim()
	return null unless normalized
	if /^\d+$/.test(normalized)
		return parseInt(normalized, 10)
	words = normalized.split(' ')
	values = []
	for word in words
		if /^\d+$/.test(word)
			values.push parseInt(word, 10)
		else if word of number_words
			values.push number_words[word]
		else if word in ['hundred', 'thousand']
			values.push word
		else
			return null
	return null unless values.length

	# Years are conventionally spoken as two two-digit groups:
	# "nineteen eighty-four" means 19 * 100 + 84, not 103.
	if values.length >= 2 and 'hundred' not in values and 'thousand' not in values
		first = values[0]
		rest = 0
		valid_rest = true
		for value in values.slice(1)
			if typeof value is 'number' and value < 100
				rest += value
			else
				valid_rest = false
		if valid_rest and 10 <= first <= 99 and 0 < rest < 100
			return first * 100 + rest

	total = 0
	current = 0
	for value in values
		if value is 'hundred'
			current *= 100
		else if value is 'thousand'
			total += current * 1000
			current = 0
		else
			current += value
	total + current

stemmer_cleanup = (text) ->
	if PorterStemmer?
		stemmer = PorterStemmer
	else
		stemmer = require('./lib/porter').stemmer

	return stemmer(text).replace(/ph/ig, 'f')



fuzzy_search = (needle, haystack) ->
	if removeDiacritics?
		remove_diacritics = removeDiacritics 
	else
		remove_diacritics = require('./lib/removeDiacritics').removeDiacritics

	if levenshtein?
		damlev = levenshtein
	else
		damlev = require('./lib/levenshtein').levenshtein 

	haystack = remove_diacritics(haystack)
		.replace(/\.\s?/g, ' ')
		# .replace(/([A-Z])\.\s?([A-Z])/g, '$1$2') # this helps the acronym detector
		# .replace(/([A-Za-z])\.?\s/g, '$1 ') # this helps the acronym detector
	proper_needle = /^[A-Z]/.test(needle)
	needle = remove_diacritics(needle.toLowerCase())

	needle_number = parse_number_text(needle)
	haystack_number = parse_number_text(haystack)
	if needle_number isnt null and haystack_number isnt null and needle_number is haystack_number
		return 'NUMERIC'
	
	# console.log needle, haystack

	# console.log haystack
	if 2 <= haystack.length <= 4 # this is for acronyms
		haystack = haystack.toUpperCase()

	plainstack = haystack.toLowerCase().replace(/[^a-z]/g, '')
	plainneedle = needle.replace(/[^a-z]/g, '')
	
	stem = stemmer_cleanup(needle)
	
	ERROR_RATIO = 0.25 # magic number i pulled out of my ass
	
	composite_acronym = ''
	for word in haystack.split(/\s|\-/)
		# combine all the capitalesque letters
		if /^[A-Z]+$/.test(word) and 1 <= word.length <= 4
			composite_acronym += word


	for word in haystack.split(/\s|\-/)
		word = word.toLowerCase()

		return true if needle is word

		plain = damlev(word, needle)
		plaid = plain / Math.min(word.length, needle.length)
		error_ratio = ERROR_RATIO
		# Short proper nouns have many confusable near-neighbors in quizbowl
		# (Monet/Manet is the canonical example). Keep fuzzy matching for
		# ordinary words, but require a materially larger edit distance for
		# short capitalized answer tokens.
		strict_proper = proper_needle and word.length is needle.length and 4 <= word.length <= 6
		if strict_proper
			error_ratio = 0.19
		
		# console.log plaid, word, needle

		if strict_proper
			# The edit distance is already cost-weighted. For short proper
			# nouns, do not dilute a vowel-only substitution by word length;
			# that substitution often names a different person or work.
			return true if plain <= error_ratio
		else
			return true if plaid <= error_ratio
		
		xylem = stemmer_cleanup(word)

		diff = damlev(xylem, stem)
		frac = diff / Math.min(xylem.length, stem.length)

		# console.log frac, word, needle
		
		if strict_proper
			return true if diff <= error_ratio
		else
			return true if frac <= error_ratio

		if needle.length > 6 and word.indexOf(needle.slice(0, 4)) is 0
			# this is for incomplete statements and the ilk

			return true

		if needle.length is 1 and word.indexOf(needle) is 0
			
			# this is for combining words
			return true
	
	# console.log 'merp', needle, haystack

	if needle of equivalence_map
		for word in equivalence_map[needle]
			if " #{haystack.toLowerCase()} ".indexOf(" #{word} ") isnt -1
				return 'EQUIV' + word

			
	if 2 <= composite_acronym.length <= 4
		common_acronym_words = ['AM', 'AN', 'AS', 'AT', 'BE', 'BY', 'DO', 'GO', 'HE', 'IF', 'IN', 'IS', 'IT', 'ME', 'MY', 'NO', 'OF', 'OH', 'ON', 'OR', 'SO', 'TO', 'UP', 'US', 'WE']
		if composite_acronym not in common_acronym_words and composite_acronym.toLowerCase().indexOf(needle[0]) isnt -1
			return 'ACRONYM'


	return 'PARTIAL' if plainneedle.length >= 3 and plainstack.indexOf(plainneedle) != -1

	
	return false


acronyms_for_front = (front) ->
	segments = []
	current = []
	current_bold = null
	for [bold, token] in front
		if current_bold isnt null and bold isnt current_bold
			segments.push current if current.length
			current = []
		current_bold = bold
		current.push token
	segments.push current if current.length
	all_tokens = []
	for [bold, token] in front
		all_tokens.push token
	segments.push all_tokens

	acronyms = []
	for segment in segments
		letters = []
		for token in segment
			clean = token.replace(/[^A-Za-z0-9]/g, '')
			continue unless clean
			letters.push clean.charAt(0).toUpperCase()
		acronym = letters.join('')
		if 2 <= acronym.length <= 8 and acronym not in acronyms
			acronyms.push acronym
	acronyms

text_has_acronym = (text, acronym) ->
	return false unless acronym
	words = (text.toUpperCase().replace(/[^A-Z0-9\s]/g, ' ').replace(/\s+/g, ' ').trim().split(' '))
	common_words = ['AM', 'AN', 'AS', 'AT', 'BE', 'BY', 'DO', 'GO', 'HE', 'IF', 'IN', 'IS', 'IT', 'ME', 'MY', 'NO', 'OF', 'OH', 'ON', 'OR', 'SO', 'TO', 'UP', 'US', 'WE']
	explicit_uppercase = acronym.length is 2 and text.indexOf(acronym) isnt -1
	for word in words when word
		continue if acronym.length is 2 and not explicit_uppercase and word in common_words
		return true if word is acronym
	compact = words.join('')
	return true if compact is acronym and !(acronym.length is 2 and not explicit_uppercase and compact in common_words)
	singles = ''
	for word in words when word
		if word.length is 1
			singles += word
		else
			singles += ' '
	single_compact = singles.replace(/\s+/g, '')
	return true if single_compact.indexOf(acronym) isnt -1 and !(acronym.length is 2 and not explicit_uppercase and single_compact in common_words)
	false

check_answer = (tokens, text, question = '', config = {}) ->
	# these are words which are deemed to be trivial and thus not counted as unbold (though may still be counted as bold)
	text = text
		.replace(/[^\w\s\-\+]/g, '')
		.replace(/l(ol)+/g, 'lol')
		.replace(/\s+/g, ' ')
		.replace(/['"‘’“”`]/g, '') # apostrophes and quotes are useless
		.replace(/\./g, ' ') # remove periods because they're kind of useless
		.replace(/\ +/g, ' ') # condense multiple spaces
		.trim() # removing leading and trailing spaces

	stopwords = "a and any as at election battle war by can de do for from have her him his in is it l la le my o of on or she so that the this to was y lol derp merp haha river mount lake city state".split(' ')

	# Recognize standard multiword acronyms directly. The token-by-token
	# matcher historically handled some of these implicitly, but compound
	# input such as "LOTR: ROTK" confused the length-based anti-sniping
	# heuristic even when the correct acronym was explicit.
	for [prefix, front, preposition, back, suffix] in tokens
		continue if 'not' in prefix or 'prompt' in prefix
		for acronym in acronyms_for_front(front)
			if text_has_acronym(text, acronym)
				return 'accept'

	judgements = []
	index = 0
	mode_either = false
	negative_reject = false
	numeric_equivalent_matches = 0
	cat_tokens = []

	all_tokens = []
	for [prefix, front, preposition, back, suffix] in tokens
		for [bold, token] in front
			all_tokens.push token

	question_match = []
	question = question.toLowerCase()
	lower_cat_tokens = (word.toLowerCase() for word in cat_tokens)

	for word in text.split(/\s/)
		word = word.toLowerCase()
		if word in stopwords
			question_match.push word
			continue
		continue if !word or word.length <= 2 or word in lower_cat_tokens
		if question.indexOf(word) != -1
			question_match.push word

	for [prefix, front, preposition, back, suffix] in tokens
		index++
		bold_match = []
		unbold_match = []
		bold_miss = []
		unbold_miss = []
		bolded = []
		unbold = []

		# evaluate errything
		acronym_matches = 0
		text_matches = 0
		partial_matches = 0
		numeric_matches = 0
		processed = for [bold, token] in front
			match = fuzzy_search(token, text)
			if match is 'PARTIAL'
				if config.no_partial
					match = false
				else
					partial_matches++
			else if match is 'ACRONYM'
				if config.no_acronym
					match = false
				else
					acronym_matches++
			else if match is 'NUMERIC'
				numeric_matches++
				numeric_equivalent_matches++
				text_matches++
			else if match
				text_matches++
			
			[bold, token, match]
		
		# console.log processed

		for [bold, token, match] in processed
			if acronym_matches + text_matches < 2 and match is 'ACRONYM'
				match = false
			if partial_matches < 2 and match is 'PARTIAL'
				match = false
			trivial = token.toLowerCase() in stopwords
			bold_match.push token if match and bold
			unbold_match.push token if match and !bold and !trivial
			unbold_miss.push token if !match and !bold and !trivial
			bold_miss.push token if !match and bold
			bolded.push token if bold
			unbold.push token if !bold and !trivial

			if match.toString().slice(0, 5) is 'EQUIV'
				cat_tokens.push match.slice(5)
			else
				cat_tokens.push token if match
		
		matchiness = bold_match.length + unbold_match.length #+ (0.002 / (index + 20))

		level = 0 # 0 = reject, 1 = prompt, 2 = accept		
		
		if bold_match.length > 0
			if mode_either
				level = 2
			else if bold_miss.length > 0
				# when you play the game of acronyms, you win or you die
				if acronym_matches > text_matches and acronym_matches + text_matches < 4 
					level = 0
				else
					level = 1
			else
				level = 2
		else
			if bolded.length is 0 and unbold_match.length > 0
				level = 2
			else if unbold_match.length > unbold.length / 2 # more than half of the unbolds
				level = 1
			else
				level = 0
				
		# console.log prefix, front, preposition, back, suffix
		# console.log bolded, unbold
		# console.log bold_match, unbold_match, bold_miss, text, level, matchiness
		
		mode_either = false

		if 'either' in prefix
			# console.log 'either'
			mode_either = true
		else if 'not' in prefix
			negative_length = 0
			for [bold, token] in front
				negative_length += token.length
			# A negated answer normally names the whole disallowed response
			# ("just Georgia" or "AIDS"). If the response is substantially
			# longer, it may instead be the complete correct answer containing
			# the negated words, so only reject close exact-length matches.
			if level >= 1 and text.length <= negative_length + 3
				negative_reject = true
		else if 'prompt' in prefix
			if level is 2
				judgements.push [matchiness, 1]
			else if level is 1
				judgements.push [matchiness, 1] # or maybe reject
			else
				judgements.push [matchiness, 0]
		else
			if level is 2
				judgements.push [matchiness, 2]
			else if level is 1
				judgements.push [matchiness, 1]
			else
				judgements.push [matchiness, 0]
	
	# console.log judgements

	return 'reject' if negative_reject

	sorted = judgements.sort ([_a, a], [_b, b]) -> b - a

	[matchiness_prime, judgement_prime] = sorted[0]

	sorted = (a for a in sorted when a[0] is matchiness_prime)

	jury = sorted.sort ([_a, a], [_b, b]) -> b - a
	
	# console.log jury

	[matchiness, judgement] = jury[0]
	
	lower_all_tokens = (word.toLowerCase() for word in all_tokens)
	question_match = (word for word in question_match when word not in lower_all_tokens)

	# do not accept answers which are shorter than their clues
	match_frac = (cat_tokens.join(' ').length + question_match.join(' ').length) / text.length
	match_diff = (cat_tokens.join(' ').length + question_match.join(' ').length) - text.length
	# console.log match_frac, match_diff, cat_tokens, question_match, text.length

	# console.log cat_tokens, question_match

	if numeric_equivalent_matches is 0 and (match_frac < 0.6 or (match_diff < -7 and match_frac < 0.7))
		return 'reject'
	if judgement is 0
		return 'reject'
	if judgement is 1
		return 'prompt'
	if judgement is 2
		return 'accept'
	


safeCheckAnswer = (compare, answer, question, config = {}) ->
	try
		tokens = tokenize_line(answer)
		result = check_answer(tokens, compare, question, config)
		if result is 'accept'
			return true
		else if result is 'prompt'
			return 'prompt'
		else
			return false
	catch err
		return false

if exports?
	exports.checkAnswer = safeCheckAnswer
	exports.tokenize_line = tokenize_line
	exports.raw_check_answer = check_answer
	exports.parse_number_text = parse_number_text
else if window?
	window.checkAnswer = safeCheckAnswer
