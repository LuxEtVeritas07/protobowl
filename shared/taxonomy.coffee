# Shared question taxonomy and filtering helpers. This file is loaded both in
# Node and in the browser bundle, so it intentionally has no environment-specific imports.

packet_difficulty_labels = [
	'Pop Culture'
	'Middle School'
	'Easy High School'
	'Regular High School'
	'Hard High School'
	'National High School'
	'Easy College'
	'Medium College'
	'Regionals College'
	'Nationals College'
	'Open'
]

difficulty_groups =
	'Pop Culture': [0]
	'MS': [1]
	'HS': [2, 3, 4, 5]
	'College': [6, 7, 8, 9]
	'Open': [10]

difficulty_order = ['MS', 'HS', 'College', 'Open', 'Pop Culture'].concat(packet_difficulty_labels)

category_tree =
	'Literature': ['American Literature', 'British Literature', 'Classical Literature', 'European Literature', 'World Literature', 'Other Literature', 'Long Fiction', 'Poetry', 'Short Fiction', 'Drama', 'Misc Literature']
	'History': ['American History', 'Ancient History', 'European History', 'World History', 'Other History']
	'Science': ['Biology', 'Chemistry', 'Physics', 'Other Science', 'Math', 'Astronomy', 'Earth Science', 'Computer Science']
	'Fine Arts': ['Visual Fine Arts', 'Auditory Fine Arts', 'Other Fine Arts', 'Architecture', 'Opera', 'Film']
	'Religion': []
	'Mythology': []
	'Philosophy': []
	'Social Science': ['Anthropology', 'Economics', 'Linguistics', 'Psychology', 'Sociology', 'Other Social Science']
	'Current Events': []
	'Geography': []
	'Other Academic': []
	'Pop Culture': ['Movies', 'Music', 'Sports', 'Television', 'Video Games', 'Other Pop Culture']

category_aliases =
	'trash': 'pop culture'
	'popculture': 'pop culture'
	'pop culture': 'pop culture'
	'current events': 'current events'
	'other academic': 'other academic'

normalize_taxonomy_token = (value) ->
	(value + '')
		.toLowerCase()
		.replace(/&/g, ' and ')
		.replace(/[^a-z0-9]+/g, ' ')
		.trim()

canonical_category = (value) ->
	normalized = normalize_taxonomy_token(value)
	category_aliases[normalized] || normalized

difficulty_number_for = (value) ->
	if typeof value is 'number'
		return value
	normalized = normalize_taxonomy_token(value)
	for number, label of packet_difficulty_labels
		return +number if normalize_taxonomy_token(label) is normalized
	return null

difficulty_matches = (question, selected) ->
	return true unless selected
	return true if selected is 'Any'
	return true if question?.difficulty is selected
	return true if question?.packet_difficulty is selected

	selected_number = difficulty_number_for(selected)
	if selected_number?
		return true if +question?.difficulty_number is +selected_number
	else if selected of difficulty_groups and question?.difficulty_number?
		return +question.difficulty_number in difficulty_groups[selected]

	# Legacy questions do not have numeric packet difficulty metadata. Preserve the
	# original broad-string behavior for them.
	return true if question?.difficulty is selected
	false

category_matches = (question, selected) ->
	if typeof selected is 'object' and selected isnt null
		for key, enabled of selected when enabled > 0
			return true if category_matches(question, key)
		return false

	return true unless selected
	return true if selected in ['Everything', 'custom']

	wanted = canonical_category(selected)
	return true unless wanted

	candidates = [question?.category, question?.subcategory, question?.alternate_subcategory]
	selected_parent = null
	for parent, children of category_tree
		selected_parent = parent if canonical_category(parent) is wanted
	for candidate in candidates
		continue unless candidate
		candidate_canonical = canonical_category(candidate)
		return true if candidate_canonical is wanted
		if selected_parent
			for child in category_tree[selected_parent]
				return true if canonical_category(child) is candidate_canonical
	false

year_matches = (question, min_year, max_year) ->
	year = +question?.year || 0
	return false if min_year and year and year < +min_year
	return false if max_year and year and year > +max_year
	# Questions without years remain available rather than silently disappearing.
	true


parent_category = (value) ->
	wanted = canonical_category(value)
	for parent, children of category_tree
		return parent if canonical_category(parent) is wanted
		for child in children
			return parent if canonical_category(child) is wanted
	null

broad_difficulty = (value) ->
	number = difficulty_number_for(value)
	if number?
		for broad, numbers of difficulty_groups
			return broad if +number in numbers
	return value

question_matches = (question, difficulty, category, min_year, max_year) ->
	difficulty_matches(question, difficulty) and category_matches(question, category) and year_matches(question, min_year, max_year)

taxonomy_api = {
	packet_difficulty_labels
	difficulty_groups
	difficulty_order
	category_tree
	category_matches
	difficulty_number_for
	difficulty_matches
	year_matches
	question_matches
	canonical_category
	parent_category
	broad_difficulty
}

if exports?
	exports.packet_difficulty_labels = packet_difficulty_labels
	exports.difficulty_groups = difficulty_groups
	exports.difficulty_order = difficulty_order
	exports.category_tree = category_tree
	exports.category_matches = category_matches
	exports.difficulty_number_for = difficulty_number_for
	exports.difficulty_matches = difficulty_matches
	exports.year_matches = year_matches
	exports.question_matches = question_matches
	exports.canonical_category = canonical_category
	exports.parent_category = parent_category
	exports.broad_difficulty = broad_difficulty
else if window?
	window.ProtobowlTaxonomy = taxonomy_api
