fs = require 'fs'
path = require 'path'
crypto = require 'crypto'
taxonomy = require '../shared/taxonomy'

questions = []
question_by_id = {}
filter_queues = {}
ready_callbacks = []
initialized = false

sha1 = (text) ->
	hash = crypto.createHash('sha1')
	hash.update(text + '')
	hash.digest('hex')

first_existing = (candidates) ->
	for candidate in candidates
		return candidate if fs.existsSync(candidate)
	null

question_dir = ->
	first_existing [
		path.resolve(__dirname, '../release/questions')       # compiled build/server
		path.resolve(__dirname, '../debug/questions')         # compiled debug build
		path.resolve(process.cwd(), 'release/questions')      # running inside build
		path.resolve(process.cwd(), 'build/release/questions')
		path.resolve(process.cwd(), 'debug/questions')
		path.resolve(process.cwd(), 'build/debug/questions')
		path.resolve(__dirname, '../../client/static/questions')
		path.resolve(__dirname, '../client/static/questions')  # source server
		path.resolve(process.cwd(), 'client/static/questions')
		path.resolve(process.cwd(), '../client/static/questions')
	]

room_dir = ->
	first_existing([
		path.resolve(__dirname, '../../data/rooms')
		path.resolve(__dirname, '../data/rooms')
	]) || path.resolve(process.cwd(), 'data/rooms')

parse_chunk = (filename) ->
	code = fs.readFileSync filename, 'utf8'
	line = code.split(/\r?\n/)[1] || ''
	json = line.slice(line.indexOf('=') + 1).trim().replace(/;$/, '')
	payload = JSON.parse(json)
	for row in payload.questions
		question = {}
		for field, index in payload.fields
			question[field] = row[index]
		question.qid = question.id
		question.seen = 0
		question

fisher_yates = (list) ->
	arr = list.slice(0)
	i = arr.length
	while --i > 0
		j = Math.floor(Math.random() * (i + 1))
		[arr[i], arr[j]] = [arr[j], arr[i]]
	arr

load_questions = ->
	return if questions.length
	dir = question_dir()
	unless dir
		console.error 'question corpus not found; run tools/build_question_corpus.py'
		return
	files = fs.readdirSync(dir).filter((name) -> /^qb-\d+\.js$/.test(name)).sort (a, b) ->
		(+a.match(/\d+/)[0]) - (+b.match(/\d+/)[0])
	for file in files
		for question in parse_chunk(path.join(dir, file))
			questions.push question
			question_by_id[question.qid] = question
	console.log "loaded #{questions.length} local questions from #{files.length} chunks"

finish_init = ->
	initialized = true
	for callback in ready_callbacks.splice(0)
		callback()

initialize_remote = (callback) ->
	try
		load_questions()
	catch err
		console.error 'failed loading question corpus', err.stack
	callback?()
	finish_init()

filter_questions = (diff, cat, min_year, max_year) ->
	questions.filter (question) ->
		taxonomy.question_matches(question, diff, cat, min_year, max_year)

listProps = (prop) ->
	propmap = {}
	for question in questions
		propmap[question[prop]] = 1 if question[prop]
	return (key for key of propmap)

handle_report = (data) ->
	line = JSON.stringify({ date: new Date().toISOString(), report: data }) + '\n'
	fs.appendFile path.join(process.cwd(), 'question-reports.log'), line, -> null

get_types = -> ['qb']

count_cache = {}
base_category_counts = null

compute_base_category_counts = ->
	counts = {}
	for question in questions
		matched = {}
		for value in [question.category, question.subcategory, question.alternate_subcategory]
			continue unless value
			canonical = taxonomy.canonical_category(value)
			continue unless canonical
			unless matched[canonical]
				matched[canonical] = true
				counts[canonical] = (counts[canonical] || 0) + 1
			parent = taxonomy.parent_category(value)
			if parent
				parent_canonical = taxonomy.canonical_category(parent)
				unless matched[parent_canonical]
					matched[parent_canonical] = true
					counts[parent_canonical] = (counts[parent_canonical] || 0) + 1
	counts

count_questions = (type, diff, cat, cb, min_year, max_year) ->
	key = JSON.stringify([type, diff, cat, min_year || 0, max_year || 0])
	return cb(count_cache[key]) if count_cache[key]?
	if !diff and typeof cat is 'string' and cat and !min_year and !max_year
		base_category_counts ?= compute_base_category_counts()
		count = base_category_counts[taxonomy.canonical_category(cat)] || 0
	else
		count = filter_questions(diff, cat, min_year, max_year).length
	count_cache[key] = count
	cb count

get_categories = (type) ->
	available = {}
	available[cat] = 1 for cat in listProps('category')
	available[subcat] = 1 for subcat in listProps('subcategory')
	available[subcat] = 1 for subcat in listProps('alternate_subcategory')
	ordered = []
	for parent, children of taxonomy.category_tree
		ordered.push parent if available[parent] or parent in ['Literature', 'History', 'Science', 'Fine Arts']
		for child in children
			ordered.push child if available[child]
	for cat in listProps('category')
		ordered.push cat unless cat in ordered
	ordered

get_difficulties = (type) ->
	ordered = []
	for label in taxonomy.difficulty_order
		ordered.push label unless label in ordered
	ordered

get_parameters = (type, difficulty, cb) -> cb get_difficulties(), get_categories()

get_by_id = (id, cb) -> cb question_by_id[id] || null

get_question = (type, diff, cat, cb, min_year, max_year) ->
	key = JSON.stringify([type, diff, cat, min_year || 0, max_year || 0])
	queue = filter_queues[key]
	unless queue and queue.length
		matches = filter_questions(diff, cat, min_year, max_year)
		queue = fisher_yates(matches)
		filter_queues[key] = queue
	if queue.length
		question = queue.shift()
		filter_queues[key] = queue
		cb question
	else
		delete filter_queues[key]
		cb null

room_file = (name) ->
	path.join(room_dir(), sha1(name + '') + '.json')

archiveRoom = (room, callback) ->
	return callback?(room?.name) unless room?.name
	try
		fs.mkdirSync room_dir(), { recursive: true }
		data = room.serialize()
		data.archived = Date.now()
		filename = room_file(room.name)
		tmp = filename + '.tmp-' + process.pid + '-' + Date.now() + '-' + Math.random().toString(36).slice(2)
		fs.writeFile tmp, JSON.stringify(data), 'utf8', (err) ->
			if err
				console.error 'failed writing room archive', room.name, err
				callback?(room.name)
				return
			fs.rename tmp, filename, (rename_err) ->
				console.error 'failed committing room archive', room.name, rename_err if rename_err
				callback?(room.name)
	catch err
		console.error 'failed archiving room', room.name, err
		callback?(room.name)

loadRoom = (name, callback) ->
	fs.readFile room_file(name), 'utf8', (err, contents) ->
		return callback(null) if err
		try
			callback JSON.parse(contents)
		catch parse_err
			console.error 'ignoring corrupt room archive', name, parse_err
			callback null

class SavedDocument
	constructor: (data) ->
		for key, value of data
			this[key] = value
	save: (callback) -> callback?(null, this)

# Local mode has no mutable remote question database. These stubs keep report and
# moderation code inert instead of crashing when those actions are invoked.
Question =
	findById: (id, callback) -> callback null, null

ModLog = SavedDocument

generate_hmac = (cookie_base) ->
	cookie_secret = process.env.PROTOBOWL_COOKIE_SECRET || 'protobowl-local-development-secret'
	sha1(cookie_secret + sha1(sha1(cookie_base) + sha1(cookie_secret)))

secure_cookie = (data) ->
	cookie_base = encodeURIComponent(JSON.stringify(data))
	return generate_hmac(cookie_base) + '&' + cookie_base

parse_cookie = (string) ->
	try
		[pseudo_hmac, cookie_base] = (string + '').split('&')
		if generate_hmac(cookie_base) is pseudo_hmac
			return JSON.parse(decodeURIComponent(cookie_base))
	null

check_moderator_pw = (user, password, callback) ->
	expected = process.env.PROTOBOWL_MODERATOR_PASSWORD
	if expected and password is expected
		room_name = user?.room?.name
		callback {
			name: process.env.PROTOBOWL_MODERATOR_NAME || 'Moderator'
			jurisdiction: if room_name then [room_name] else []
		}
	else
		callback null

authorized = (req, callback) -> callback false

exports.get_by_id = get_by_id
exports.get_question = get_question
exports.count_questions = count_questions
exports.get_categories = get_categories
exports.get_difficulties = get_difficulties
exports.get_parameters = get_parameters
exports.get_types = get_types
exports.initialize_remote = initialize_remote
exports.handle_report = handle_report
exports.archiveRoom = archiveRoom
exports.loadRoom = loadRoom
exports.Question = Question
exports.ModLog = ModLog
exports.secure_cookie = secure_cookie
exports.parse_cookie = parse_cookie
exports.check_moderator_pw = check_moderator_pw
exports.authorized = authorized
exports.ready = (fn) ->
	if initialized
		fn()
	else
		ready_callbacks.push fn
