# Shared question taxonomy helpers.
# The database contains years of inconsistent category and difficulty labels.
# These functions canonicalize those labels while preserving the original
# classification as a subcategory whenever it is more specific.

canonical_categories = [
	'Literature',
	'History',
	'Science',
	'Fine Arts',
	'Mythology',
	'Religion',
	'Philosophy',
	'Social Science',
	'Geography',
	'Current Events',
	'Trash',
	'General'
]

category_aliases =
	'literature': 'Literature'
	'lit': 'Literature'
	'language arts': 'Literature'
	'american literature': 'Literature'
	'british literature': 'Literature'
	'english literature': 'Literature'
	'european literature': 'Literature'
	'world literature': 'Literature'
	'poetry': 'Literature'
	'drama': 'Literature'
	'novels': 'Literature'
	'history': 'History'
	'american history': 'History'
	'us history': 'History'
	'u s history': 'History'
	'european history': 'History'
	'ancient history': 'History'
	'world history': 'History'
	'british history': 'History'
	'canadian history': 'History'
	'latin american history': 'History'
	'asian history': 'History'
	'african history': 'History'
	'science': 'Science'
	'biology': 'Science'
	'chemistry': 'Science'
	'physics': 'Science'
	'math': 'Science'
	'mathematics': 'Science'
	'astronomy': 'Science'
	'earth science': 'Science'
	'geology': 'Science'
	'computer science': 'Science'
	'computers': 'Science'
	'technology': 'Science'
	'engineering': 'Science'
	'fine arts': 'Fine Arts'
	'art': 'Fine Arts'
	'visual arts': 'Fine Arts'
	'painting': 'Fine Arts'
	'sculpture': 'Fine Arts'
	'architecture': 'Fine Arts'
	'music': 'Fine Arts'
	'classical music': 'Fine Arts'
	'opera': 'Fine Arts'
	'jazz': 'Fine Arts'
	'mythology': 'Mythology'
	'myth': 'Mythology'
	'greek mythology': 'Mythology'
	'roman mythology': 'Mythology'
	'norse mythology': 'Mythology'
	'religion': 'Religion'
	'bible': 'Religion'
	'christianity': 'Religion'
	'islam': 'Religion'
	'judaism': 'Religion'
	'hinduism': 'Religion'
	'buddhism': 'Religion'
	'philosophy': 'Philosophy'
	'ethics': 'Philosophy'
	'logic': 'Philosophy'
	'metaphysics': 'Philosophy'
	'epistemology': 'Philosophy'
	'social science': 'Social Science'
	'social sciences': 'Social Science'
	'economics': 'Social Science'
	'psychology': 'Social Science'
	'anthropology': 'Social Science'
	'sociology': 'Social Science'
	'linguistics': 'Social Science'
	'political science': 'Social Science'
	'civics': 'Social Science'
	'geography': 'Geography'
	'physical geography': 'Geography'
	'human geography': 'Geography'
	'current events': 'Current Events'
	'current event': 'Current Events'
	'news': 'Current Events'
	'trash': 'Trash'
	'pop culture': 'Trash'
	'popular culture': 'Trash'
	'sports': 'Trash'
	'games': 'Trash'
	'video games': 'Trash'
	'tv': 'Trash'
	'television': 'Trash'
	'film': 'Trash'
	'movies': 'Trash'
	'general': 'General'
	'general knowledge': 'General'
	'potpourri': 'General'
	'miscellaneous': 'General'
	'other': 'General'

difficulty_aliases =
	'ms': 'MS'
	'middle school': 'MS'
	'middle-school': 'MS'
	'junior high': 'MS'
	'hs': 'HS'
	'high school': 'HS'
	'high-school': 'HS'
	'highschool': 'HS'
	'college': 'College'
	'university': 'College'
	'collegiate': 'College'
	'academic': 'College'
	'open': 'Open'
	'masters': 'Open'
	'master': 'Open'
	'professional': 'Open'

normalize_label = (value) ->
	(value + '')
		.toLowerCase()
		.replace(/&/g, ' and ')
		.replace(/[\._\-\/]+/g, ' ')
		.replace(/[^a-z0-9 ]/g, '')
		.replace(/\s+/g, ' ')
		.trim()

title_case = (value) ->
	(value + '').replace /\w\S*/g, (word) ->
		word.charAt(0).toUpperCase() + word.slice(1).toLowerCase()

canonical_category = (value) ->
	return '' unless value
	key = normalize_label(value)
	return '' unless key
	if category_aliases[key]
		return category_aliases[key]
	# Packet writers often use labels like "Science - Chemistry" or
	# "Literature (American)". Exact aliases are preferable, but these
	# containment checks make the rollup useful for otherwise unseen labels.
	for alias, canonical of category_aliases
		if key.length > alias.length and key.indexOf(alias) isnt -1
			return canonical
	for canonical in canonical_categories
		return canonical if key is normalize_label(canonical)
	title_case(value)

category_matches = (actual, requested) ->
	return true unless requested
	return true if requested is 'custom'
	canonical_category(actual) is canonical_category(requested)

canonical_difficulty = (value) ->
	return '' unless value
	key = normalize_label(value)
	return '' unless key
	return difficulty_aliases[key] if difficulty_aliases[key]
	for alias, canonical of difficulty_aliases
		if key.length > alias.length and key.indexOf(alias) isnt -1
			return canonical
	if key.indexOf('middle school') isnt -1
		return 'MS'
	if key.indexOf('high school') isnt -1
		return 'HS'
	if key.indexOf('college') isnt -1 or key.indexOf('university') isnt -1
		return 'College'
	if key.indexOf('open') isnt -1 or key.indexOf('masters') isnt -1
		return 'Open'
	(value + '').toUpperCase()

canonical_packet_difficulty = (value) ->
	return '' unless value
	key = normalize_label(value)
	return '' unless key
	if key in ['novice', 'easy', 'easiest', 'jv', 'junior varsity', 'middle school'] or key.indexOf('novice') isnt -1 or key.indexOf('easy') isnt -1
		return 'Novice'
	if key in ['regular', 'standard', 'normal', 'medium', 'invitational'] or key.indexOf('regular') isnt -1 or key.indexOf('standard') isnt -1
		return 'Regular'
	if key in ['hard', 'advanced', 'difficult', 'varsity', 'regional', 'regionals', 'sectional', 'sectionals', 'winter'] or key.indexOf('hard') isnt -1 or key.indexOf('advanced') isnt -1 or key.indexOf('regional') isnt -1 or key.indexOf('sectional') isnt -1
		return 'Hard'
	if key in ['expert', 'open', 'masters', 'national', 'nationals', 'championship', 'elite'] or key.indexOf('expert') isnt -1 or key.indexOf('national') isnt -1 or key.indexOf('masters') isnt -1 or key.indexOf('open') isnt -1
		return 'Expert'
	''

infer_packet_difficulty = (question = {}) ->
	for value in [question.packet_difficulty, question.packetDifficulty, question.difficulty_hint, question.round, question.tournament]
		found = canonical_packet_difficulty(value)
		return found if found
	switch canonical_difficulty(question.difficulty)
		when 'MS' then 'Novice'
		when 'HS' then 'Regular'
		when 'College' then 'Regular'
		when 'Open' then 'Expert'
		else ''

canonicalize_question = (question) ->
	return question unless question
	original_category = question.category
	canonical_cat = canonical_category(original_category)
	if canonical_cat
		if original_category and normalize_label(original_category) isnt normalize_label(canonical_cat) and !question.subcategory
			question.subcategory = title_case(original_category)
		question.category = canonical_cat
	question.difficulty = canonical_difficulty(question.difficulty) if question.difficulty
	question.packet_difficulty = infer_packet_difficulty(question)
	question.year = parseInt(question.year, 10) if question.year and typeof question.year isnt 'number'
	question

if exports?
	exports.canonical_categories = canonical_categories
	exports.canonical_category = canonical_category
	exports.category_matches = category_matches
	exports.canonical_difficulty = canonical_difficulty
	exports.canonical_packet_difficulty = canonical_packet_difficulty
	exports.infer_packet_difficulty = infer_packet_difficulty
	exports.canonicalize_question = canonicalize_question
else if window?
	window.ProtobowlTaxonomy = {
		canonical_categories,
		canonical_category,
		category_matches,
		canonical_difficulty,
		canonical_packet_difficulty,
		infer_packet_difficulty,
		canonicalize_question
	}
